import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rescuemesh_ai/mesh/mesh_protocol.dart';
import 'package:rescuemesh_ai/mesh/mesh_transport_layer.dart';
import 'package:rescuemesh_ai/models/models.dart';

/// Transport test double with hand-cranked peers and inbound traffic.
class FakeTransport implements MeshTransportLayer {
  final peerCtrl = StreamController<PeerEvent>.broadcast();
  final inboundCtrl = StreamController<MeshEnvelope>.broadcast();
  final fileCtrl = StreamController<FileArrival>.broadcast();
  final List<MeshEnvelope> sent = [];
  final List<(String, String)> sentFiles = [];
  int peers = 0;

  @override
  Stream<PeerEvent> get peerEvents => peerCtrl.stream;

  @override
  Stream<MeshEnvelope> get inbound => inboundCtrl.stream;

  @override
  Stream<FileArrival> get fileArrivals => fileCtrl.stream;

  @override
  Future<void> sendFileToAll(String transferId, String filePath) async =>
      sentFiles.add((transferId, filePath));

  @override
  bool get isRunning => true;

  @override
  int get connectedPeerCount => peers;

  @override
  Future<void> start({
    required String localId,
    required String localName,
    required DeviceRole role,
  }) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> sendToAll(MeshEnvelope envelope) async => sent.add(envelope);

  void connectPeer(String id) {
    peers++;
    peerCtrl.add(PeerEvent(kind: PeerEventKind.connected, peerId: id));
  }

  void disconnectPeer(String id) {
    peers--;
    peerCtrl.add(PeerEvent(kind: PeerEventKind.lost, peerId: id));
  }

  Future<void> receive(MeshEnvelope e) async {
    inboundCtrl.add(e);
    await Future<void>.delayed(Duration.zero); // let the engine process
  }
}

MeshEnvelope chat(String id, {String to = '*', int ttl = 6, int hops = 0}) =>
    MeshEnvelope(
      id: id,
      type: EnvelopeType.chat,
      fromId: 'peer-x',
      fromName: 'Peer X',
      fromRole: DeviceRole.victim,
      to: to,
      body: 'hello',
      priority: MessagePriority.medium,
      ttl: ttl,
      hops: hops,
    );

void main() {
  late FakeTransport transport;
  late RelayEngine engine;

  setUp(() {
    transport = FakeTransport();
    engine = RelayEngine(localId: 'me', transport: transport);
  });

  tearDown(() => engine.dispose());

  test('envelope survives an encode/decode round trip', () {
    final original = chat('m1', to: 'me', ttl: 4, hops: 2);
    final decoded = MeshEnvelope.decode(original.encode());
    expect(decoded.id, original.id);
    expect(decoded.type, original.type);
    expect(decoded.to, 'me');
    expect(decoded.ttl, 4);
    expect(decoded.hops, 2);
    expect(decoded.priority, MessagePriority.medium);
    expect(decoded.attachment, isNull);
  });

  test('attachment metadata survives encode/decode and relaying', () {
    final original = MeshEnvelope(
      id: 'f1',
      type: EnvelopeType.chat,
      fromId: 'peer-x',
      fromName: 'Peer X',
      fromRole: DeviceRole.victim,
      to: 'me',
      body: 'damage-report.pdf',
      priority: MessagePriority.medium,
      attachment:
          const AttachmentMeta(name: 'damage-report.pdf', size: 2400000),
    );
    final decoded = MeshEnvelope.decode(original.encode());
    expect(decoded.attachment?.name, 'damage-report.pdf');
    expect(decoded.attachment?.size, 2400000);
    final relayed = decoded.relayedCopy();
    expect(relayed.attachment?.name, 'damage-report.pdf');
  });

  test('duplicate envelopes are suppressed', () async {
    transport.connectPeer('p1');
    final deliveredIds = <String>[];
    engine.delivered.listen((e) => deliveredIds.add(e.id));

    await transport.receive(chat('m1', to: 'me'));
    await transport.receive(chat('m1', to: 'me')); // same id again
    await Future<void>.delayed(Duration.zero);

    expect(deliveredIds, ['m1']);
  });

  test('broadcast is relayed with ttl-1 and hops+1, dead at ttl 0', () async {
    transport.connectPeer('p1');

    await transport.receive(chat('m2', ttl: 3, hops: 1));
    await Future<void>.delayed(Duration.zero);
    final relayed =
        transport.sent.where((e) => e.type == EnvelopeType.chat).toList();
    expect(relayed, hasLength(1));
    expect(relayed.single.ttl, 2);
    expect(relayed.single.hops, 2);

    await transport.receive(chat('m3', ttl: 0));
    await Future<void>.delayed(Duration.zero);
    expect(
      transport.sent.where((e) => e.id == 'm3'),
      isEmpty,
      reason: 'expired ttl must not be forwarded',
    );
  });

  test('store-carry-forward: queued offline, drained urgent-first on '
      'peer connect', () async {
    // No peers connected: both messages must be stored.
    final lowFirst = MeshEnvelope(
      id: 'low',
      type: EnvelopeType.chat,
      fromId: 'me',
      fromName: 'Me',
      fromRole: DeviceRole.victim,
      to: '*',
      body: 'ok noted',
      priority: MessagePriority.low,
    );
    final critical = MeshEnvelope(
      id: 'crit',
      type: EnvelopeType.chat,
      fromId: 'me',
      fromName: 'Me',
      fromRole: DeviceRole.victim,
      to: '*',
      body: 'trapped need help',
      priority: MessagePriority.critical,
    );

    final statuses = <String, DeliveryStatus>{};
    engine.acks.listen((a) => statuses[a.messageId] = a.status);

    await engine.send(lowFirst);
    await engine.send(critical);
    await Future<void>.delayed(Duration.zero);

    expect(statuses['low'], DeliveryStatus.stored);
    expect(statuses['crit'], DeliveryStatus.stored);
    expect(transport.sent, isEmpty);
    expect(engine.dtnQueue, hasLength(2));

    // A peer appears — queue drains, critical message leaves first.
    transport.connectPeer('p1');
    await Future<void>.delayed(Duration.zero);

    expect(engine.dtnQueue, isEmpty);
    expect(transport.sent.first.id, 'crit');
    expect(statuses['crit'], DeliveryStatus.relaying);
  });

  test('incoming chat for me is delivered and acked, not re-relayed',
      () async {
    transport.connectPeer('p1');
    final deliveredIds = <String>[];
    engine.delivered.listen((e) => deliveredIds.add(e.id));

    await transport.receive(chat('m4', to: 'me', hops: 2));
    await Future<void>.delayed(Duration.zero);

    expect(deliveredIds, ['m4']);
    final acks =
        transport.sent.where((e) => e.type == EnvelopeType.ack).toList();
    expect(acks, hasLength(1));
    expect(acks.single.body, 'm4'); // ack carries original message id
    expect(
      transport.sent.where((e) => e.type == EnvelopeType.chat),
      isEmpty,
      reason: 'direct message consumed by recipient must not be re-relayed',
    );
  });

  test('link drop: unconfirmed message falls back to Stored, then is '
      'retransmitted and delivered on reconnect', () async {
    final statuses = <DeliveryStatus>[];
    engine.acks.listen((a) {
      if (a.messageId == 'm10') statuses.add(a.status);
    });

    // Sent over a live link... but the ack never arrives (Wi-Fi died).
    transport.connectPeer('p1');
    await Future<void>.delayed(Duration.zero); // connect event settles
    await engine.send(MeshEnvelope(
      id: 'm10',
      type: EnvelopeType.chat,
      fromId: 'me',
      fromName: 'Me',
      fromRole: DeviceRole.victim,
      to: 'p1',
      body: 'are you there?',
      priority: MessagePriority.medium,
    ));
    expect(transport.sent.where((e) => e.id == 'm10'), hasLength(1));

    // The last link drops: message must fall back to the DTN queue.
    transport.disconnectPeer('p1');
    await Future<void>.delayed(Duration.zero);
    expect(statuses.last, DeliveryStatus.stored);
    expect(engine.dtnQueue.map((e) => e.id), contains('m10'));

    // Peer returns: retransmit, and this time the ack arrives.
    transport.connectPeer('p1');
    await Future<void>.delayed(Duration.zero);
    expect(transport.sent.where((e) => e.id == 'm10'), hasLength(2));
    expect(statuses.last, DeliveryStatus.relaying);

    await transport.receive(MeshEnvelope(
      id: 'ack-m10-p1',
      type: EnvelopeType.ack,
      fromId: 'p1',
      fromName: '',
      fromRole: DeviceRole.relay,
      to: 'me',
      body: 'm10',
      priority: MessagePriority.medium,
      ackStatus: DeliveryStatus.delivered,
      hops: 1,
    ));
    expect(statuses.last, DeliveryStatus.delivered);
    expect(engine.unackedCount, 0); // confirmed — no more retries

    // Later reconnects must NOT resend a confirmed message.
    transport.disconnectPeer('p1');
    transport.connectPeer('p1');
    await Future<void>.delayed(Duration.zero);
    expect(transport.sent.where((e) => e.id == 'm10'), hasLength(2));
  });

  test('duplicate direct message is re-acked so a lost ack can recover',
      () async {
    transport.connectPeer('p1');
    final deliveredIds = <String>[];
    engine.delivered.listen((e) => deliveredIds.add(e.id));

    await transport.receive(chat('m11', to: 'me'));
    await transport.receive(chat('m11', to: 'me')); // retransmission
    await Future<void>.delayed(Duration.zero);

    expect(deliveredIds, ['m11'], reason: 'delivered to the UI only once');
    expect(
      transport.sent.where((e) => e.type == EnvelopeType.ack),
      hasLength(2),
      reason: 'both copies acked — the first ack may have been lost',
    );
  });

  test('file message ack is deferred until the file is confirmed',
      () async {
    transport.connectPeer('p1');
    final deliveredIds = <String>[];
    engine.delivered.listen((e) => deliveredIds.add(e.id));

    await transport.receive(MeshEnvelope(
      id: 'f2',
      type: EnvelopeType.chat,
      fromId: 'peer-x',
      fromName: 'Peer X',
      fromRole: DeviceRole.victim,
      to: 'me',
      body: 'photo.jpg',
      priority: MessagePriority.medium,
      attachment: const AttachmentMeta(name: 'photo.jpg', size: 1000),
    ));
    await Future<void>.delayed(Duration.zero);

    // Announcement reaches the UI ("Receiving…") but the sender must
    // NOT see "delivered" yet — the file hasn't arrived.
    expect(deliveredIds, ['f2']);
    expect(
      transport.sent.where((e) => e.type == EnvelopeType.ack),
      isEmpty,
      reason: 'no delivery ack before the file itself lands',
    );

    engine.confirmFileReceived('f2', 'peer-x');
    await Future<void>.delayed(Duration.zero);
    final acks =
        transport.sent.where((e) => e.type == EnvelopeType.ack).toList();
    expect(acks, hasLength(1));
    expect(acks.single.body, 'f2');
  });

  test('confirmFileReceived still acks after a restart (no pending entry)',
      () async {
    transport.connectPeer('p1');
    await Future<void>.delayed(Duration.zero);

    // Fresh engine — simulates the receiver reopening the app.
    engine.confirmFileReceived('old-f1', 'peer-x');
    await Future<void>.delayed(Duration.zero);
    final acks =
        transport.sent.where((e) => e.type == EnvelopeType.ack).toList();
    expect(acks, hasLength(1));
    expect(acks.single.body, 'old-f1');
    expect(acks.single.to, 'peer-x');
  });

  test('fileRequest to me surfaces the transfer id; outgoing requests '
      'use unique ids so retries are never deduped', () async {
    transport.connectPeer('p1');
    final requests = <String>[];
    engine.fileRequests.listen(requests.add);

    await transport.receive(MeshEnvelope(
      id: 'freq-f9-p1-0',
      type: EnvelopeType.fileRequest,
      fromId: 'p1',
      fromName: '',
      fromRole: DeviceRole.relay,
      to: 'me',
      body: 'f9',
      priority: MessagePriority.high,
    ));
    expect(requests, ['f9']);

    engine.requestFile('f9', 'p1');
    engine.requestFile('f9', 'p1'); // retry must not share an id
    final sent = transport.sent
        .where((e) => e.type == EnvelopeType.fileRequest)
        .toList();
    expect(sent, hasLength(2));
    expect(sent[0].id, isNot(sent[1].id));
    expect(sent.every((e) => e.body == 'f9'), isTrue);
  });

  test('periodic retry resends unconfirmed messages until acked', () async {
    final fast = FakeTransport();
    final fastEngine = RelayEngine(
      localId: 'me',
      transport: fast,
      retryInterval: const Duration(milliseconds: 40),
    );
    fast.connectPeer('p1');
    await Future<void>.delayed(Duration.zero);

    await fastEngine.send(MeshEnvelope(
      id: 'm20',
      type: EnvelopeType.chat,
      fromId: 'me',
      fromName: 'Me',
      fromRole: DeviceRole.victim,
      to: 'p1',
      body: 'still there?',
      priority: MessagePriority.medium,
    ));

    // No ack arrives — the retry timer must keep resending.
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final resends = fast.sent.where((e) => e.id == 'm20').length;
    expect(resends, greaterThanOrEqualTo(2),
        reason: 'initial send plus at least one timed retry');

    // Ack lands — retries stop.
    await fast.receive(MeshEnvelope(
      id: 'ack-m20-p1',
      type: EnvelopeType.ack,
      fromId: 'p1',
      fromName: '',
      fromRole: DeviceRole.relay,
      to: 'me',
      body: 'm20',
      priority: MessagePriority.medium,
      ackStatus: DeliveryStatus.delivered,
      hops: 1,
    ));
    final countAfterAck = fast.sent.where((e) => e.id == 'm20').length;
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(fast.sent.where((e) => e.id == 'm20').length, countAfterAck);

    await fastEngine.dispose();
  });

  test('ack addressed to me surfaces as a delivery report', () async {
    transport.connectPeer('p1');
    final events = <AckEvent>[];
    engine.acks.listen(events.add);

    await transport.receive(MeshEnvelope(
      id: 'ack-m5-p1',
      type: EnvelopeType.ack,
      fromId: 'p1',
      fromName: '',
      fromRole: DeviceRole.relay,
      to: 'me',
      body: 'm5',
      priority: MessagePriority.high,
      ackStatus: DeliveryStatus.delivered,
      hops: 3,
    ));
    await Future<void>.delayed(Duration.zero);

    expect(events, hasLength(1));
    expect(events.single.messageId, 'm5');
    expect(events.single.status, DeliveryStatus.delivered);
    expect(events.single.hops, 3);
  });
}
