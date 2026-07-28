import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../models/models.dart';
import 'mesh_transport_layer.dart';

/// Metadata for a file travelling alongside an envelope. The bytes
/// stream separately as a Nearby file payload keyed by the envelope id,
/// so large files never block the chat channel.
class AttachmentMeta {
  const AttachmentMeta({required this.name, required this.size});

  final String name;
  final int size;

  Map<String, dynamic> toJson() => {'n': name, 's': size};

  static AttachmentMeta? fromJson(Map<String, dynamic>? json) =>
      json == null
          ? null
          : AttachmentMeta(name: json['n'] as String, size: json['s'] as int);
}

/// Wire format for everything travelling across the mesh.
class MeshEnvelope {
  MeshEnvelope({
    required this.id,
    required this.type,
    required this.fromId,
    required this.fromName,
    required this.fromRole,
    required this.to, // peer id, or '*' for broadcast
    required this.body,
    required this.priority,
    this.ttl = RelayEngine.maxTtl,
    this.hops = 0,
    this.ackStatus,
    this.attachment,
    DateTime? timestamp,
  }) : timestamp = timestamp ?? DateTime.now();

  final String id;
  final EnvelopeType type;
  final String fromId;
  final String fromName;
  final DeviceRole fromRole;
  final String to;
  final String body;
  final MessagePriority priority;
  final int ttl;
  final int hops;

  /// For [EnvelopeType.ack]: the delivery status being reported.
  final DeliveryStatus? ackStatus;

  /// File metadata when this chat message carries an attachment.
  final AttachmentMeta? attachment;

  final DateTime timestamp;

  MeshEnvelope relayedCopy() => MeshEnvelope(
        id: id,
        type: type,
        fromId: fromId,
        fromName: fromName,
        fromRole: fromRole,
        to: to,
        body: body,
        priority: priority,
        ttl: ttl - 1,
        hops: hops + 1,
        ackStatus: ackStatus,
        attachment: attachment,
        timestamp: timestamp,
      );

  Map<String, dynamic> toJson() => {
        'v': 1,
        'id': id,
        'type': type.name,
        'fromId': fromId,
        'fromName': fromName,
        'fromRole': fromRole.index,
        'to': to,
        'body': body,
        'priority': priority.index,
        'ttl': ttl,
        'hops': hops,
        'ackStatus': ackStatus?.index,
        'att': attachment?.toJson(),
        'ts': timestamp.millisecondsSinceEpoch,
      };

  static MeshEnvelope fromJson(Map<String, dynamic> json) => MeshEnvelope(
        id: json['id'] as String,
        type: EnvelopeType.values.byName(json['type'] as String),
        fromId: json['fromId'] as String,
        fromName: json['fromName'] as String,
        fromRole: DeviceRole.values[json['fromRole'] as int],
        to: json['to'] as String,
        body: json['body'] as String,
        priority: MessagePriority.values[json['priority'] as int],
        ttl: json['ttl'] as int,
        hops: json['hops'] as int,
        ackStatus: json['ackStatus'] == null
            ? null
            : DeliveryStatus.values[json['ackStatus'] as int],
        attachment: AttachmentMeta.fromJson(
            json['att'] as Map<String, dynamic>?),
        timestamp:
            DateTime.fromMillisecondsSinceEpoch(json['ts'] as int),
      );

  List<int> encode() => utf8.encode(jsonEncode(toJson()));

  static MeshEnvelope decode(List<int> bytes) => fromJson(
      jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>);
}

enum EnvelopeType {
  chat,
  sos,
  ack,

  /// A receiver asking the original sender to re-offer a file it is
  /// missing (body = transfer id). Sent after restarts or failed
  /// transfers so no attachment stays stuck at "receiving" forever.
  fileRequest,
}

/// Delivery-status report for a message this node originated.
class AckEvent {
  const AckEvent(this.messageId, this.status, this.hops);

  final String messageId;
  final DeliveryStatus status;
  final int hops;
}

/// The routing brain sitting between [MeshService] and the radio.
///
/// Implements the intelligent communication mechanisms from the design:
///  - controlled flooding with TTL + duplicate suppression (multi-hop relay)
///  - store-carry-forward: messages sent while disconnected wait in a
///    priority-ordered queue and are flushed when a peer connects (DTN)
///  - acknowledgements travel back so senders can track delivery
class RelayEngine {
  RelayEngine({
    required this.localId,
    required this.transport,
    this.dtnEnabled = true,
    Duration retryInterval = const Duration(seconds: 25),
  }) {
    _peerSub = transport.peerEvents.listen(_onPeerEvent);
    _inboundSub = transport.inbound.listen(_onInbound);
    // Safety net: while peers are connected, quietly resend anything
    // still unconfirmed — a lost ack must not strand a message.
    _retryTimer = Timer.periodic(retryInterval, (_) => _retryUnacked());
  }

  static const int maxTtl = 6;
  static const int _seenCapacity = 500;

  final String localId;
  final MeshTransportLayer transport;
  bool dtnEnabled;

  /// Insertion-ordered (set literals are LinkedHashSet), so [_markSeen]
  /// can evict the oldest entry first.
  final Set<String> _seen = <String>{};
  final List<MeshEnvelope> dtnQueue = [];

  /// Outbound envelopes this node originated that no delivery ack has
  /// confirmed yet — retransmitted whenever a peer (re)connects, so a
  /// dropped link (e.g. Wi-Fi turned off mid-transfer) cannot strand a
  /// message in "relaying" forever.
  final Map<String, MeshEnvelope> _unacked = {};

  @visibleForTesting
  int get unackedCount => _unacked.length;

  final _delivered = StreamController<MeshEnvelope>.broadcast();
  final _acks = StreamController<AckEvent>.broadcast();
  final _fileRequests = StreamController<String>.broadcast();

  /// File-announcement envelopes delivered to the UI whose delivery ack
  /// is held back until the file bytes actually arrive.
  final Map<String, MeshEnvelope> _pendingFileAcks = {};

  int _requestSeq = 0;

  /// Chat/SOS envelopes addressed to (or broadcast past) this node.
  Stream<MeshEnvelope> get delivered => _delivered.stream;

  /// Status reports for messages this node originated.
  Stream<AckEvent> get acks => _acks.stream;

  /// Transfer ids peers are asking this node to re-offer.
  Stream<String> get fileRequests => _fileRequests.stream;

  StreamSubscription<PeerEvent>? _peerSub;
  StreamSubscription<MeshEnvelope>? _inboundSub;
  Timer? _retryTimer;

  void _retryUnacked() {
    if (_unacked.isEmpty || transport.connectedPeerCount == 0) return;
    for (final envelope in List.of(_unacked.values)) {
      if (dtnQueue.any((q) => q.id == envelope.id)) continue;
      transport.sendToAll(envelope);
    }
  }

  // ------------------------------------------------------------------ send

  /// Sends [envelope], or stores it for later if nobody is in range.
  Future<void> send(MeshEnvelope envelope) async {
    _markSeen(envelope.id);
    _unacked[envelope.id] = envelope;
    if (transport.connectedPeerCount > 0) {
      _acks.add(AckEvent(envelope.id, DeliveryStatus.relaying, 0));
      await transport.sendToAll(envelope);
    } else if (dtnEnabled) {
      // Store-carry-forward: hold until a route appears, urgent first.
      dtnQueue.add(envelope);
      _sortQueue();
      _acks.add(AckEvent(envelope.id, DeliveryStatus.stored, 0));
    } else {
      _acks.add(AckEvent(envelope.id, DeliveryStatus.pending, 0));
    }
  }

  void _sortQueue() =>
      dtnQueue.sort((a, b) => a.priority.index.compareTo(b.priority.index));

  // --------------------------------------------------------------- receive

  void _onInbound(MeshEnvelope envelope) {
    if (!_markSeen(envelope.id)) {
      // Duplicate. If it's a retransmission of a direct message to us,
      // our original ack may have been lost — answer it again. File
      // messages re-ack only once their file is confirmed received.
      if (envelope.type == EnvelopeType.chat && envelope.to == localId) {
        if (envelope.attachment == null ||
            !_pendingFileAcks.containsKey(envelope.id)) {
          _sendAck(envelope);
        }
      }
      return;
    }

    switch (envelope.type) {
      case EnvelopeType.ack:
        if (envelope.to == localId) {
          final status = envelope.ackStatus ?? DeliveryStatus.delivered;
          if (status == DeliveryStatus.delivered) {
            _unacked.remove(envelope.body); // confirmed — stop retrying
          }
          _acks.add(AckEvent(
            envelope.body, // ack body carries the original message id
            status,
            envelope.hops,
          ));
          return;
        }
      case EnvelopeType.chat:
        if (envelope.to == localId || envelope.to == '*') {
          _delivered.add(envelope);
          if (envelope.attachment != null) {
            // Hold the ack until the file bytes actually land —
            // "delivered" must mean the receiver truly has the file.
            _pendingFileAcks[envelope.id] = envelope;
          } else {
            _sendAck(envelope);
          }
          if (envelope.to == localId) return; // consumed, not relayed
        }
      case EnvelopeType.fileRequest:
        if (envelope.to == localId) {
          _fileRequests.add(envelope.body); // body = transfer id
          return;
        }
      case EnvelopeType.sos:
        _delivered.add(envelope);
        _sendAck(envelope);
    }

    _relay(envelope);
  }

  void _relay(MeshEnvelope envelope) {
    if (envelope.ttl <= 0) return;
    if (transport.connectedPeerCount > 0) {
      transport.sendToAll(envelope.relayedCopy());
    } else if (dtnEnabled && envelope.type != EnvelopeType.ack) {
      // Carry someone else's message until we meet another node.
      dtnQueue.add(envelope.relayedCopy());
      _sortQueue();
    }
  }

  /// The service confirms the file for [transferId] has fully arrived —
  /// now (and only now) the delivery ack goes back to the sender.
  /// [senderId] covers the restarted-app case where the original
  /// announcement envelope is no longer in memory.
  void confirmFileReceived(String transferId, String senderId) {
    final original = _pendingFileAcks.remove(transferId);
    if (original != null) {
      _sendAck(original);
      return;
    }
    final ack = MeshEnvelope(
      id: 'ack-$transferId-$localId',
      type: EnvelopeType.ack,
      fromId: localId,
      fromName: '',
      fromRole: DeviceRole.relay,
      to: senderId,
      body: transferId,
      priority: MessagePriority.medium,
      ackStatus: DeliveryStatus.delivered,
      hops: 1,
    );
    _markSeen(ack.id);
    if (transport.connectedPeerCount > 0) {
      transport.sendToAll(ack);
    }
  }

  /// Ask [senderId] to re-offer the file for [transferId] — used after a
  /// restart or failed transfer. Every request carries a fresh id so
  /// duplicate suppression along the path can never block a retry.
  void requestFile(String transferId, String senderId) {
    final request = MeshEnvelope(
      id: 'freq-$transferId-$localId-'
          '${DateTime.now().microsecondsSinceEpoch}-${_requestSeq++}',
      type: EnvelopeType.fileRequest,
      fromId: localId,
      fromName: '',
      fromRole: DeviceRole.relay,
      to: senderId,
      body: transferId,
      priority: MessagePriority.high,
    );
    _markSeen(request.id);
    if (transport.connectedPeerCount > 0) {
      transport.sendToAll(request);
    }
  }

  void _sendAck(MeshEnvelope original) {
    final ack = MeshEnvelope(
      id: 'ack-${original.id}-$localId',
      type: EnvelopeType.ack,
      fromId: localId,
      fromName: '',
      fromRole: DeviceRole.relay,
      to: original.fromId,
      body: original.id,
      priority: original.priority,
      ackStatus: DeliveryStatus.delivered,
      hops: original.hops,
    );
    _markSeen(ack.id);
    if (transport.connectedPeerCount > 0) {
      transport.sendToAll(ack);
    }
  }

  // ----------------------------------------------------------------- peers

  void _onPeerEvent(PeerEvent event) {
    if (event.kind == PeerEventKind.connected) {
      _flushOutbound();
    } else if (transport.connectedPeerCount == 0 && dtnEnabled) {
      // Last link gone (radio off, peer walked away): everything still
      // unconfirmed falls back into the store-carry-forward queue.
      var requeued = false;
      for (final envelope in _unacked.values) {
        if (dtnQueue.any((q) => q.id == envelope.id)) continue;
        dtnQueue.add(envelope);
        _acks.add(AckEvent(envelope.id, DeliveryStatus.stored, 0));
        requeued = true;
      }
      if (requeued) _sortQueue();
    }
  }

  /// A peer (re)connected: flush the store-carry-forward queue urgent
  /// first, then retransmit anything sent earlier but never confirmed
  /// (its ack may have been lost when a link dropped).
  Future<void> _flushOutbound() async {
    final sentNow = <String>{};
    final queued = List<MeshEnvelope>.from(dtnQueue);
    dtnQueue.clear();
    for (final envelope in queued) {
      sentNow.add(envelope.id);
      _acks.add(AckEvent(envelope.id, DeliveryStatus.relaying, 0));
      await transport.sendToAll(envelope);
    }
    for (final envelope in List.of(_unacked.values)) {
      if (sentNow.contains(envelope.id)) continue;
      _acks.add(AckEvent(envelope.id, DeliveryStatus.relaying, 0));
      await transport.sendToAll(envelope);
    }
  }

  // ------------------------------------------------------------------ misc

  /// Returns false when [id] was already seen (duplicate suppression).
  bool _markSeen(String id) {
    if (_seen.contains(id)) return false;
    _seen.add(id);
    if (_seen.length > _seenCapacity) {
      _seen.remove(_seen.first); // evict oldest
    }
    return true;
  }

  Future<void> dispose() async {
    _retryTimer?.cancel();
    await _peerSub?.cancel();
    await _inboundSub?.cancel();
    await _delivered.close();
    await _acks.close();
    await _fileRequests.close();
  }
}
