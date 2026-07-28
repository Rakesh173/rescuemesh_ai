import 'dart:async';
import 'dart:math';

import '../models/models.dart';
import 'mesh_protocol.dart';
import 'mesh_transport_layer.dart';

/// Demo transport: fakes nearby peers and acknowledgement traffic so the
/// full stack (RelayEngine, DTN queue, UI) runs without radio hardware.
/// Used on emulators and in demo mode.
class SimulatedTransport implements MeshTransportLayer {
  SimulatedTransport({this.autoConnectPeers = true});

  /// When false, peers only appear after [start] is called again
  /// (used by tests to control connectivity).
  final bool autoConnectPeers;

  final _rng = Random();
  final _peerEvents = StreamController<PeerEvent>.broadcast();
  final _inbound = StreamController<MeshEnvelope>.broadcast();
  final _fileArrivals = StreamController<FileArrival>.broadcast();

  final Map<String, PeerEvent> _connected = {};
  final Set<Timer> _timers = {};
  Timer? _discoveryTimer;
  bool _running = false;

  // Every device is a relay, so demo peers are simply people's phones.
  static const List<(String, DeviceRole)> demoPeers = [
    ('Arun R', DeviceRole.rescuer),
    ('Priya S', DeviceRole.victim),
    ('Meena T', DeviceRole.victim),
    ('Karthik M', DeviceRole.victim),
    ('NDRF Team 3', DeviceRole.rescuer),
    ('Vijay K', DeviceRole.rescuer),
    ('Divya K', DeviceRole.victim),
    ('Suresh V', DeviceRole.rescuer),
  ];

  @override
  Stream<PeerEvent> get peerEvents => _peerEvents.stream;

  @override
  Stream<MeshEnvelope> get inbound => _inbound.stream;

  @override
  Stream<FileArrival> get fileArrivals => _fileArrivals.stream;

  @override
  bool get isRunning => _running;

  @override
  int get connectedPeerCount => _connected.length;

  @override
  Future<void> start({
    required String localId,
    required String localName,
    required DeviceRole role,
  }) async {
    if (_running) return;
    _running = true;

    if (!autoConnectPeers) return;

    // Peers appear progressively, as in a real discovery sweep.
    var index = 0;
    _discoveryTimer = Timer.periodic(const Duration(milliseconds: 900), (t) {
      if (!_running || index >= demoPeers.length) {
        t.cancel();
        return;
      }
      final (name, peerRole) = demoPeers[index];
      final event = PeerEvent(
        kind: PeerEventKind.connected,
        peerId: 'sim-$index',
        name: name,
        role: peerRole,
        transport: _rng.nextBool()
            ? MeshTransport.bluetooth
            : MeshTransport.wifiDirect,
        signalStrength: 0.35 + _rng.nextDouble() * 0.6,
        hops: 1 + _rng.nextInt(3),
      );
      _connected[event.peerId] = event;
      _peerEvents.add(event);
      index++;
    });
  }

  @override
  Future<void> stop() async {
    _running = false;
    _discoveryTimer?.cancel();
    for (final t in _timers) {
      t.cancel();
    }
    _timers.clear();
    for (final peer in _connected.values) {
      _peerEvents.add(PeerEvent(kind: PeerEventKind.lost, peerId: peer.peerId));
    }
    _connected.clear();
  }

  @override
  Future<void> sendFileToAll(String transferId, String filePath) async {
    // Demo peers don't consume files — the sender's copy is local and
    // the size-scaled ack delay in [sendToAll] simulates the transfer.
  }

  @override
  Future<void> sendToAll(MeshEnvelope envelope) async {
    // Simulate the far side: after a priority-scaled multi-hop journey,
    // a delivery ack finds its way back to us.
    if (envelope.type == EnvelopeType.ack) return;
    final hops = 1 + _rng.nextInt(3);
    var delay = (envelope.priority.index + 1) * 900 + hops * 250;
    // Attachments take longer to stream — cap so demos stay snappy.
    final attachmentSize = envelope.attachment?.size ?? 0;
    delay += (attachmentSize ~/ 40000).clamp(0, 4000);
    _schedule(Duration(milliseconds: delay), () {
      _inbound.add(MeshEnvelope(
        id: 'ack-${envelope.id}-sim',
        type: EnvelopeType.ack,
        fromId: 'sim-remote',
        fromName: '',
        fromRole: DeviceRole.relay,
        to: envelope.fromId,
        body: envelope.id,
        priority: envelope.priority,
        ackStatus: DeliveryStatus.delivered,
        hops: hops,
      ));
    });
  }

  void _schedule(Duration delay, void Function() action) {
    late final Timer timer;
    timer = Timer(delay, () {
      _timers.remove(timer);
      if (_running) action();
    });
    _timers.add(timer);
  }

  Future<void> dispose() async {
    await stop();
    await _peerEvents.close();
    await _inbound.close();
    await _fileArrivals.close();
  }
}
