import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:nearby_connections/nearby_connections.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/models.dart' as models;
import 'mesh_protocol.dart';
import 'mesh_transport_layer.dart';

enum PermissionOutcome { granted, denied, permanentlyDenied }

/// Real mesh transport over the Google Nearby Connections API, which
/// drives Bluetooth + Wi-Fi Direct under the hood (Android).
///
/// Topology: P2P_CLUSTER — every device both advertises and discovers,
/// so the cluster forms without any coordinator. Connections are
/// accepted automatically: in a disaster scenario reachability matters
/// more than pairing ceremony (payloads are envelope-encoded and can be
/// end-to-end encrypted at the protocol layer).
class NearbyTransport implements MeshTransportLayer {
  NearbyTransport();

  static const String _serviceId = 'com.cit.rescuemesh';
  static const Strategy _strategy = Strategy.P2P_CLUSTER;

  final _peerEvents = StreamController<PeerEvent>.broadcast();
  final _inbound = StreamController<MeshEnvelope>.broadcast();
  final _fileArrivals = StreamController<FileArrival>.broadcast();

  // Incoming file payload state: a file is complete when we have its
  // temp uri (FILE payload), its metadata (filemap bytes message) and
  // the SUCCESS transfer update — these arrive in any order.
  final Map<int, String> _payloadUri = {};
  final Map<int, (String, String)> _payloadMeta = {}; // id -> (tid, name)
  final Set<int> _payloadDone = {};
  final Set<String> _completedTransfers = {};

  /// endpointId -> advertised "name|roleIndex|nodeId" label.
  final Map<String, String> _endpointLabel = {};

  /// endpointId -> the peer's stable node id (connected endpoints only).
  final Map<String, String> _endpointNode = {};

  bool _running = false;
  String _localLabel = '';

  @override
  Stream<PeerEvent> get peerEvents => _peerEvents.stream;

  @override
  Stream<MeshEnvelope> get inbound => _inbound.stream;

  @override
  Stream<FileArrival> get fileArrivals => _fileArrivals.stream;

  @override
  bool get isRunning => _running;

  @override
  int get connectedPeerCount => _endpointNode.length;

  /// Runtime permissions Nearby Connections needs, per Android version.
  ///
  /// Requesting a permission the manifest doesn't declare for the current
  /// SDK auto-denies without showing a dialog, so the set must match the
  /// OS version exactly:
  ///  - 13+ (33): Bluetooth trio + NEARBY_WIFI_DEVICES (no location —
  ///    BLUETOOTH_SCAN is flagged neverForLocation)
  ///  - 12  (31–32): Bluetooth trio + fine location
  ///  - 11 and below: fine location (Bluetooth is install-time)
  static Future<PermissionOutcome> requestPermissions() async {
    if (!Platform.isAndroid) return PermissionOutcome.granted;
    final sdk = (await DeviceInfoPlugin().androidInfo).version.sdkInt;

    final needed = <Permission>[
      if (sdk >= 31) ...[
        Permission.bluetoothScan,
        Permission.bluetoothAdvertise,
        Permission.bluetoothConnect,
      ],
      if (sdk >= 33) Permission.nearbyWifiDevices,
      if (sdk < 33) Permission.location,
    ];

    // Android 13+: ask to show the "mesh active" notification used by
    // the background service. Denial never blocks the mesh itself.
    if (sdk >= 33) {
      await Permission.notification.request();
    }

    final results = await needed.request();
    if (results.values
        .every((s) => s.isGranted || s == PermissionStatus.limited)) {
      return PermissionOutcome.granted;
    }
    return results.values.any((s) => s.isPermanentlyDenied)
        ? PermissionOutcome.permanentlyDenied
        : PermissionOutcome.denied;
  }

  @override
  Future<void> start({
    required String localId,
    required String localName,
    required models.DeviceRole role,
  }) async {
    if (_running) return;
    _running = true;
    // '|' separates label fields — strip it from the display name.
    final safeName = localName.replaceAll('|', '/');
    _localLabel = '$safeName|${role.index}|$localId';

    try {
      await Nearby().startAdvertising(
        _localLabel,
        _strategy,
        serviceId: _serviceId,
        onConnectionInitiated: _onConnectionInitiated,
        onConnectionResult: _onConnectionResult,
        onDisconnected: _onDisconnected,
      );

      await _startDiscovery();
    } catch (e) {
      _running = false; // leave a clean state for the next attempt
      rethrow;
    }
  }

  Future<void> _startDiscovery() async {
    await Nearby().startDiscovery(
      _localLabel,
      _strategy,
      serviceId: _serviceId,
      onEndpointFound: (id, name, serviceId) async {
        // Both sides discover each other; only one requests to avoid
        // a simultaneous-connect collision.
        if (_localLabel.compareTo(name) < 0) {
          try {
            await Nearby().requestConnection(
              _localLabel,
              id,
              onConnectionInitiated: _onConnectionInitiated,
              onConnectionResult: _onConnectionResult,
              onDisconnected: _onDisconnected,
            );
          } catch (e) {
            debugPrint('NearbyTransport: requestConnection failed ($e)');
            _scheduleRediscovery();
          }
        }
      },
      onEndpointLost: (id) {
        if (id != null) _onDisconnected(id);
      },
    );
  }

  Timer? _rediscoverTimer;

  /// Links on real devices drop (radio toggled, distance, payload burst).
  /// Nearby Connections will not always re-fire onEndpointFound for a
  /// peer it already reported, so when the last peer is gone we restart
  /// the discovery cycle until someone connects again.
  void _scheduleRediscovery() {
    if (!_running || _rediscoverTimer != null) return;
    _rediscoverTimer = Timer(const Duration(seconds: 3), () async {
      _rediscoverTimer = null;
      if (!_running || _endpointNode.isNotEmpty) return;
      try {
        await Nearby().stopDiscovery();
        await _startDiscovery();
        debugPrint('NearbyTransport: discovery restarted');
      } catch (e) {
        debugPrint('NearbyTransport: rediscovery failed, retrying ($e)');
      }
      // Keep cycling until a peer connects or the mesh is stopped.
      if (_endpointNode.isEmpty) _scheduleRediscovery();
    });
  }

  void _onConnectionInitiated(String id, ConnectionInfo info) {
    _endpointLabel[id] = info.endpointName;
    Nearby().acceptConnection(
      id,
      onPayLoadRecieved: (endpointId, payload) {
        if (payload.type == PayloadType.FILE) {
          // File streams in on its own channel; chat stays responsive.
          final uri = payload.uri;
          if (uri != null) {
            _payloadUri[payload.id] = uri;
            _tryFinishFile(payload.id);
          }
          return;
        }
        final bytes = payload.bytes;
        if (bytes == null) return;
        _handleBytes(bytes);
      },
      onPayloadTransferUpdate: (endpointId, update) {
        if (update.status == PayloadStatus.SUCCESS &&
            _payloadUri.containsKey(update.id)) {
          _payloadDone.add(update.id);
          _tryFinishFile(update.id);
        } else if (update.status == PayloadStatus.FAILURE ||
            update.status == PayloadStatus.CANCELED) {
          // Partial transfer (link dropped, app closed): discard the
          // bookkeeping so a later re-offer can complete cleanly.
          _payloadUri.remove(update.id);
          _payloadMeta.remove(update.id);
          _payloadDone.remove(update.id);
        }
      },
    );
  }

  void _handleBytes(Uint8List bytes) {
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map<String, dynamic>) return;
      if (decoded['fm'] == 1) {
        // Filemap control message: links a Nearby payload id to the
        // chat message (transfer id) announcing the file.
        final payloadId = decoded['pid'] as int;
        _payloadMeta[payloadId] =
            (decoded['tid'] as String, decoded['name'] as String);
        _tryFinishFile(payloadId);
      } else {
        _inbound.add(MeshEnvelope.fromJson(decoded));
      }
    } catch (e) {
      debugPrint('NearbyTransport: undecodable payload dropped ($e)');
    }
  }

  /// Completes a file arrival once uri + metadata + SUCCESS all landed.
  Future<void> _tryFinishFile(int payloadId) async {
    final uri = _payloadUri[payloadId];
    final meta = _payloadMeta[payloadId];
    if (uri == null || meta == null || !_payloadDone.contains(payloadId)) {
      return;
    }
    _payloadUri.remove(payloadId);
    _payloadMeta.remove(payloadId);
    _payloadDone.remove(payloadId);

    final (transferId, name) = meta;
    if (!_completedTransfers.add(transferId)) return; // duplicate offer

    try {
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory(p.join(docs.path, 'received_files'));
      await dir.create(recursive: true);
      final dest = p.join(dir.path, '${transferId}_$name');
      final ok = await Nearby().copyFileAndDeleteOriginal(uri, dest);
      if (ok) {
        _fileArrivals.add(FileArrival(transferId, dest));
      } else {
        _completedTransfers.remove(transferId); // allow a retry
      }
    } catch (e) {
      debugPrint('NearbyTransport: saving received file failed ($e)');
      _completedTransfers.remove(transferId);
    }
  }

  @override
  Future<void> sendFileToAll(String transferId, String filePath) async {
    for (final id in _endpointNode.keys.toList()) {
      try {
        final payloadId = await Nearby().sendFilePayload(id, filePath);
        // Follow with the filemap so the receiver can name the payload.
        final map = jsonEncode({
          'fm': 1,
          'pid': payloadId,
          'tid': transferId,
          'name': p.basename(filePath),
        });
        await Nearby()
            .sendBytesPayload(id, Uint8List.fromList(utf8.encode(map)));
      } catch (e) {
        debugPrint('NearbyTransport: file send to $id failed ($e)');
      }
    }
  }

  void _onConnectionResult(String id, Status status) {
    if (status != Status.CONNECTED) {
      _endpointLabel.remove(id);
      _scheduleRediscovery();
      return;
    }
    final parts = (_endpointLabel[id] ?? '').split('|');
    final name = parts.isNotEmpty && parts.first.isNotEmpty
        ? parts.first
        : 'Device $id';
    final roleIndex =
        parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0;
    // Peers advertise their stable node id; fall back to the endpoint id
    // for peers running an older app version.
    final nodeId =
        parts.length > 2 && parts[2].isNotEmpty ? parts[2] : id;
    _endpointNode[id] = nodeId;
    _peerEvents.add(PeerEvent(
      kind: PeerEventKind.connected,
      peerId: nodeId,
      name: name,
      role: models.DeviceRole.values[
          roleIndex.clamp(0, models.DeviceRole.values.length - 1)],
      transport: models.MeshTransport.bluetooth,
      signalStrength: 0.8,
    ));
  }

  void _onDisconnected(String id) {
    _endpointLabel.remove(id);
    final nodeId = _endpointNode.remove(id);
    if (nodeId != null) {
      _peerEvents.add(PeerEvent(kind: PeerEventKind.lost, peerId: nodeId));
    }
    if (_endpointNode.isEmpty) _scheduleRediscovery();
  }

  @override
  Future<void> stop() async {
    _running = false;
    _rediscoverTimer?.cancel();
    _rediscoverTimer = null;
    try {
      await Nearby().stopAdvertising();
      await Nearby().stopDiscovery();
      await Nearby().stopAllEndpoints();
    } catch (e) {
      // Plugin unavailable (tests, unsupported platform) — nothing to stop.
      debugPrint('NearbyTransport: stop skipped ($e)');
    }
    _endpointLabel.clear();
    _endpointNode.clear();
  }

  @override
  Future<void> sendToAll(MeshEnvelope envelope) async {
    final bytes = Uint8List.fromList(envelope.encode());
    for (final id in _endpointNode.keys) {
      try {
        await Nearby().sendBytesPayload(id, bytes);
      } catch (e) {
        debugPrint('NearbyTransport: send to $id failed ($e)');
      }
    }
  }

  Future<void> dispose() async {
    await stop();
    await _peerEvents.close();
    await _inbound.close();
    await _fileArrivals.close();
  }
}
