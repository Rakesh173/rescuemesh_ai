import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../ai/naive_bayes_classifier.dart';
import '../ai/priority_classifier.dart';
import '../data/app_database.dart';
import '../data/message_repository.dart';
import '../data/settings_store.dart';
import 'alarm_service.dart';
import 'location_service.dart';
import 'mesh_foreground_service.dart';
import '../mesh/mesh_protocol.dart';
import '../mesh/mesh_transport_layer.dart';
import '../mesh/nearby_transport.dart';
import '../mesh/simulated_transport.dart';
import '../models/models.dart';

/// Central app state.
///
/// The UI only talks to this class. Underneath it:
///  - persists profile/settings in Hive ([SettingsStore])
///  - persists conversations/messages in SQLite ([MessageRepository])
///  - routes messages through the [RelayEngine] (dedupe, TTL relay,
///    store-carry-forward) over a [MeshTransportLayer] — either the
///    [SimulatedTransport] (demo mode) or [NearbyTransport] (real
///    Bluetooth / Wi-Fi Direct links on Android devices).
class MeshService extends ChangeNotifier {
  MeshService({
    AppDatabase? database,
    SettingsStore? settings,
    MeshTransportLayer? transport,
    PriorityClassifier? classifier,
  })  : _injectedDb = database,
        _injectedSettings = settings,
        _injectedTransport = transport,
        _classifierInjected = classifier != null,
        _classifier = classifier ?? const KeywordClassifier();

  final bool _classifierInjected;

  final AppDatabase? _injectedDb;
  final SettingsStore? _injectedSettings;
  final MeshTransportLayer? _injectedTransport;

  late final AppDatabase _db;
  late final SettingsStore _settings;
  late final MessageRepository _repo;

  MeshTransportLayer? _transport;
  RelayEngine? _engine;
  StreamSubscription<PeerEvent>? _peerSub;
  StreamSubscription<AckEvent>? _ackSub;
  StreamSubscription<MeshEnvelope>? _deliveredSub;
  StreamSubscription<FileArrival>? _fileSub;
  StreamSubscription<String>? _fileRequestSub;

  final Random _rng = Random();

  bool ready = false;
  bool _disposed = false;

  /// Stable id identifying this device inside the mesh.
  late String deviceId;

  /// Loads persisted state and brings up the mesh stack.
  Future<void> init() async {
    _db = _injectedDb ?? await AppDatabase.open();
    _settings = _injectedSettings ?? await SettingsStore.open();
    _repo = MessageRepository(_db);

    // Restore session + settings.
    isLoggedIn = _settings.isLoggedIn;
    profile = _settings.loadProfile();
    bluetoothMeshEnabled = _settings.bluetoothMeshEnabled;
    wifiDirectEnabled = _settings.wifiDirectEnabled;
    dtnEnabled = _settings.dtnEnabled;
    aiPrioritizationEnabled = _settings.aiPrioritizationEnabled;
    shareLocationInSos = _settings.shareLocationInSos;
    simulationMode = _settings.simulationMode;
    deviceId = _settings.deviceId;

    // Train the on-device AI model from the bundled dataset.
    // Falls back to keyword rules if the asset cannot be loaded.
    if (!_classifierInjected) {
      try {
        final csv =
            await rootBundle.loadString('assets/ml/priority_dataset.csv');
        _classifier = NaiveBayesClassifier.fromCsv(csv);
      } catch (e) {
        debugPrint('Priority model unavailable, using fallback: $e');
      }
    }

    // Demo mode only: seed demo conversations so the review demo has
    // content. Real mode carries no mock data at all.
    if (simulationMode && !_settings.hasSeeded) {
      await _seedData();
      _settings.hasSeeded = true;
    }

    conversations
      ..clear()
      ..addAll(await _repo.loadConversations());

    // Safeguard: demo data must never survive into real mode.
    if (!simulationMode) await _purgeDemoData();

    await _setupMeshStack();

    // The mesh must come up on its own when the app opens — after a
    // crash or restart nobody should have to remember to press Scan.
    if (isLoggedIn) unawaited(_autoStart());

    ready = true;
    notifyListeners();
  }

  /// Best-effort mesh start: never crashes the app if radios or
  /// permissions are unavailable (user can still scan manually).
  Future<void> _autoStart() async {
    try {
      await startScan();
    } catch (e) {
      isScanning = false;
      debugPrint('Mesh auto-start failed: $e');
      notifyListeners();
    }
  }

  // ------------------------------------------------------------- mesh stack

  Future<void> _setupMeshStack() async {
    await _teardownMeshStack();

    final transport = _injectedTransport ??
        (simulationMode ? SimulatedTransport() : NearbyTransport());
    final engine = RelayEngine(
      localId: deviceId,
      transport: transport,
      dtnEnabled: dtnEnabled,
    );

    _peerSub = transport.peerEvents.listen(_onPeerEvent);
    _ackSub = engine.acks.listen(_onAck);
    _deliveredSub = engine.delivered.listen(_onIncoming);
    _fileSub = transport.fileArrivals.listen(_onFileArrival);
    _fileRequestSub = engine.fileRequests.listen(_onFileRequest);

    _transport = transport;
    _engine = engine;

    // Reload the persistent DTN queue: outbound messages that were never
    // confirmed delivered (app restart, radio dropped) are handed back to
    // the engine and go out as soon as a peer connects.
    for (final (conversationId, m) in await _repo.pendingMessages()) {
      await engine.send(MeshEnvelope(
        id: m.id,
        type: m.isSos ? EnvelopeType.sos : EnvelopeType.chat,
        fromId: deviceId,
        fromName: profile.name,
        fromRole: profile.role,
        to: m.isSos ? '*' : conversationId,
        body: m.text,
        priority: m.priority,
        timestamp: m.timestamp,
        attachment: m.hasAttachment
            ? AttachmentMeta(
                name: m.attachmentName!, size: m.attachmentSize ?? 0)
            : null,
      ));
    }
  }

  Future<void> _teardownMeshStack() async {
    await _peerSub?.cancel();
    await _ackSub?.cancel();
    await _deliveredSub?.cancel();
    await _fileSub?.cancel();
    await _fileRequestSub?.cancel();
    await _engine?.dispose();
    final transport = _transport;
    _transport = null;
    _engine = null;
    if (transport is SimulatedTransport) await transport.dispose();
    if (transport is NearbyTransport) {
      await transport.dispose();
      unawaited(MeshForegroundService.stop());
    }
    devices.clear();
  }

  /// Switch between the demo transport and real Nearby Connections.
  /// Returns the permission outcome so the UI can react to denials.
  Future<PermissionOutcome> setSimulationMode(bool value) async {
    if (!value) {
      final outcome = await NearbyTransport.requestPermissions();
      if (outcome != PermissionOutcome.granted) return outcome;
    }
    simulationMode = value;
    _settings.simulationMode = value;
    isScanning = false;
    _scanStopTimer?.cancel();

    if (!value) {
      // Entering real mode: mock conversations disappear.
      await _purgeDemoData();
    } else if (!_settings.hasSeeded) {
      // Back to demo mode: restore the demo content.
      await _seedData();
      _settings.hasSeeded = true;
      conversations
        ..clear()
        ..addAll(await _repo.loadConversations());
    }

    await _setupMeshStack();
    unawaited(_autoStart());
    notifyListeners();
    return PermissionOutcome.granted;
  }

  /// Demo conversations: the seeded ones plus any chat opened with a
  /// simulated peer. Real-peer conversations are untouched.
  Future<void> _purgeDemoData() async {
    final demoIds = conversations
        .map((c) => c.id)
        .where((id) =>
            id == 'c1' || id == 'c2' || id == 'c3' || id.startsWith('sim-'))
        .toList();
    if (demoIds.isEmpty) return;
    await _repo.deleteConversations(demoIds);
    conversations.removeWhere((c) => demoIds.contains(c.id));
    _settings.hasSeeded = false;
  }

  // ---------------------------------------------------------------- profile

  UserProfile profile = UserProfile(name: 'User', role: DeviceRole.victim);

  bool isLoggedIn = false;

  void login(String name, DeviceRole role, {String emergencyContact = ''}) {
    profile
      ..name = name
      ..role = role
      ..emergencyContact = emergencyContact;
    isLoggedIn = true;
    _settings.saveProfile(profile);
    _settings.isLoggedIn = true;
    unawaited(_autoStart());
    notifyListeners();
  }

  /// Edit the profile (settings pop-up). If the mesh is up, restart the
  /// radios so peers see the new name/role in discovery.
  Future<void> updateProfile({
    required String name,
    required DeviceRole role,
    required String emergencyContact,
  }) async {
    profile
      ..name = name
      ..role = role
      ..emergencyContact = emergencyContact;
    await _settings.saveProfile(profile);
    notifyListeners();
    if (_transport?.isRunning ?? false) unawaited(reconnect());
  }

  // ----------------------------------------------------------------- settings

  bool bluetoothMeshEnabled = true;
  bool wifiDirectEnabled = true;
  bool dtnEnabled = true;
  bool aiPrioritizationEnabled = true;
  bool shareLocationInSos = true;
  bool simulationMode = true;

  void updateSetting(void Function() change) {
    change();
    _settings
      ..bluetoothMeshEnabled = bluetoothMeshEnabled
      ..wifiDirectEnabled = wifiDirectEnabled
      ..dtnEnabled = dtnEnabled
      ..aiPrioritizationEnabled = aiPrioritizationEnabled
      ..shareLocationInSos = shareLocationInSos;
    _engine?.dtnEnabled = dtnEnabled;
    notifyListeners();
  }

  // ------------------------------------------------------------------ devices

  final List<MeshDevice> devices = [];
  bool isScanning = false;
  Timer? _scanStopTimer;

  bool get meshActive =>
      (bluetoothMeshEnabled || wifiDirectEnabled) && devices.isNotEmpty;

  int get onlineDeviceCount => devices.where((d) => d.isOnline).length;

  /// Either radio is enough — Nearby Connections picks whichever medium
  /// works and upgrades Bluetooth links to Wi-Fi Direct automatically.
  bool get anyTransportEnabled =>
      bluetoothMeshEnabled || wifiDirectEnabled;

  /// Start advertising + discovering on the mesh.
  /// Returns false when both radios are disabled in settings.
  Future<bool> startScan() async {
    final transport = _transport;
    if (transport == null || isScanning) return true;
    if (!anyTransportEnabled) return false;
    isScanning = true;
    notifyListeners();

    try {
      await transport.start(
        localId: deviceId,
        localName: profile.name,
        role: profile.role,
      );
    } catch (e) {
      isScanning = false;
      debugPrint('Mesh start failed: $e');
      notifyListeners();
      return true; // radios unavailable — not a settings problem
    }

    // Real mesh up: keep receiving in background / screen-off.
    if (!simulationMode) unawaited(MeshForegroundService.start());

    // The scanning indicator stops after the initial sweep;
    // the radios stay up and peers keep joining/leaving.
    _scanStopTimer = Timer(const Duration(seconds: 9), () {
      isScanning = false;
      notifyListeners();
    });
    return true;
  }

  Future<void> stopScan() async {
    _scanStopTimer?.cancel();
    isScanning = false;
    await _transport?.stop();
    unawaited(MeshForegroundService.stop());
    notifyListeners();
  }

  /// Force a fresh radio cycle (chat-header reload button). Once the
  /// peers reconnect, the engine automatically drains the DTN queue,
  /// retransmits unconfirmed messages and re-requests missing files.
  Future<void> reconnect() async {
    final transport = _transport;
    if (transport == null) return;
    _scanStopTimer?.cancel();
    isScanning = false;
    await transport.stop();
    await startScan();
  }

  void _onPeerEvent(PeerEvent event) {
    if (_disposed) return;
    switch (event.kind) {
      case PeerEventKind.connected:
        devices.removeWhere((d) => d.id == event.peerId);
        devices.add(MeshDevice(
          id: event.peerId,
          name: event.name,
          role: event.role,
          transport: event.transport,
          signalStrength: event.signalStrength,
          hops: event.hops,
        ));
        _reofferPendingFiles();
        _requestMissingFiles();
      case PeerEventKind.lost:
        devices.removeWhere((d) => d.id == event.peerId);
    }
    notifyListeners();
  }

  /// A new link came up: re-offer files whose messages are still
  /// undelivered (the receiver dedupes by transfer id).
  void _reofferPendingFiles() {
    for (final convo in conversations) {
      for (final m in convo.messages) {
        if (m.isMe &&
            m.attachmentPath != null &&
            m.status != DeliveryStatus.delivered) {
          _transport?.sendFileToAll(m.id, m.attachmentPath!);
        }
      }
    }
  }

  /// A new link came up: ask senders again for any attachment whose
  /// file never finished arriving (e.g. the app was closed mid-stream).
  void _requestMissingFiles() {
    for (final convo in conversations) {
      for (final m in convo.messages) {
        if (!m.isMe && m.hasAttachment && m.attachmentPath == null) {
          _engine?.requestFile(m.id, convo.id);
        }
      }
    }
  }

  /// A peer wants a file re-offered (its copy never completed).
  void _onFileRequest(String transferId) {
    if (_disposed) return;
    for (final convo in conversations) {
      for (final m in convo.messages) {
        if (m.id == transferId && m.isMe && m.attachmentPath != null) {
          _transport?.sendFileToAll(transferId, m.attachmentPath!);
          return;
        }
      }
    }
  }

  /// UI action: manually re-request a stuck incoming attachment.
  void requestFileAgain(String conversationId, String messageId) {
    _engine?.requestFile(messageId, conversationId);
  }

  /// A file finished streaming in — attach it to its chat message and
  /// only now confirm delivery back to the sender.
  void _onFileArrival(FileArrival arrival) {
    if (_disposed) return;
    for (final convo in conversations) {
      final i =
          convo.messages.indexWhere((m) => m.id == arrival.transferId);
      if (i == -1) continue;
      convo.messages[i] =
          convo.messages[i].copyWith(attachmentPath: arrival.path);
      _repo.updateAttachmentPath(arrival.transferId, arrival.path);
      _engine?.confirmFileReceived(arrival.transferId, convo.id);
      notifyListeners();
      return;
    }
  }

  // ------------------------------------------------------------------- chats

  final List<Conversation> conversations = [];

  int get pendingDtnCount => conversations
      .expand((c) => c.messages)
      .where((m) =>
          m.status == DeliveryStatus.stored ||
          m.status == DeliveryStatus.pending)
      .length;

  int get deliveredTodayCount => conversations
      .expand((c) => c.messages)
      .where((m) => m.status == DeliveryStatus.delivered)
      .length;

  Conversation conversationById(String id) =>
      conversations.firstWhere((c) => c.id == id);

  /// Opens (or creates) the chat with a device from the mesh list.
  /// Conversations are keyed by the peer's stable node id, so replies
  /// from that device land in the same thread.
  String openConversationWith(MeshDevice device) {
    final existing = conversations.where((c) => c.id == device.id).toList();
    if (existing.isNotEmpty) return existing.first.id;

    final convo = Conversation(
      id: device.id,
      peerName: device.name,
      peerRole: device.role,
      messages: [],
    );
    conversations.add(convo);
    _repo.upsertConversation(convo);
    notifyListeners();
    return convo.id;
  }

  void markRead(String conversationId) {
    final convo = conversationById(conversationId);
    convo.unreadCount = 0;
    _repo.setUnread(conversationId, 0);
    notifyListeners();
  }

  PriorityClassifier _classifier;

  /// Name of the model currently classifying messages (shown in settings).
  String get classifierName => _classifier.name;

  /// On-device AI urgency classification (P1–P4).
  MessagePriority classify(String text) {
    if (!aiPrioritizationEnabled) return MessagePriority.medium;
    return _classifier.classify(text).priority;
  }

  void sendMessage(String conversationId, String text) {
    final convo = conversationById(conversationId);
    final message = MeshMessage(
      id: 'msg-${DateTime.now().microsecondsSinceEpoch}',
      text: text,
      isMe: true,
      priority: classify(text),
      status: DeliveryStatus.pending,
      timestamp: DateTime.now(),
    );
    convo.messages.add(message);
    _repo.insertMessage(conversationId, message);
    notifyListeners();

    _engine?.send(MeshEnvelope(
      id: message.id,
      type: EnvelopeType.chat,
      fromId: deviceId,
      fromName: profile.name,
      fromRole: profile.role,
      to: conversationId, // resolves to a real peer id on live meshes
      body: text,
      priority: message.priority,
    ));
  }

  /// Sends a file (image, PDF, …) into the chat. The announcement
  /// message travels like any chat message; the bytes stream on the
  /// transport's separate file channel so texting stays smooth.
  Future<void> sendFileMessage(
    String conversationId,
    String filePath,
    String fileName,
    int fileSize,
  ) async {
    final convo = conversationById(conversationId);
    final message = MeshMessage(
      id: 'msg-${DateTime.now().microsecondsSinceEpoch}',
      text: fileName,
      isMe: true,
      priority: MessagePriority.medium,
      status: DeliveryStatus.pending,
      timestamp: DateTime.now(),
      attachmentName: fileName,
      attachmentSize: fileSize,
      attachmentPath: filePath,
    );
    convo.messages.add(message);
    _repo.insertMessage(conversationId, message);
    notifyListeners();

    await _engine?.send(MeshEnvelope(
      id: message.id,
      type: EnvelopeType.chat,
      fromId: deviceId,
      fromName: profile.name,
      fromRole: profile.role,
      to: conversationId,
      body: fileName,
      priority: message.priority,
      attachment: AttachmentMeta(name: fileName, size: fileSize),
    ));
    await _transport?.sendFileToAll(message.id, filePath);
  }

  /// Delivery reports from the relay engine — persist every transition.
  void _onAck(AckEvent ack) {
    if (_disposed) return;
    for (final convo in conversations) {
      final i = convo.messages.indexWhere((m) => m.id == ack.messageId);
      if (i == -1) continue;
      final updated = convo.messages[i].copyWith(
        status: ack.status,
        hops: ack.hops > 0 ? ack.hops : null,
      );
      convo.messages[i] = updated;
      _repo.updateMessageStatus(ack.messageId, ack.status,
          hops: ack.hops > 0 ? ack.hops : null);
      notifyListeners();
      return;
    }
    // Ack for an SOS broadcast: count distinct reached devices.
    if (_sosMessageId != null && ack.messageId == _sosMessageId) {
      sosReachedDevices++;
      notifyListeners();
    }
  }

  /// Chat/SOS envelopes from other nodes arriving at this device.
  void _onIncoming(MeshEnvelope envelope) {
    if (_disposed) return;

    // After a restart the engine's duplicate cache is empty, so a
    // retransmission of a message we already stored can reach here.
    for (final convo in conversations) {
      final i = convo.messages.indexWhere((m) => m.id == envelope.id);
      if (i == -1) continue;
      final existing = convo.messages[i];
      if (existing.hasAttachment && existing.attachmentPath != null) {
        // We already have the file too — tell the sender to stop.
        _engine?.confirmFileReceived(envelope.id, envelope.fromId);
      }
      return;
    }

    final message = MeshMessage(
      id: envelope.id,
      text: envelope.body,
      isMe: false,
      senderName: envelope.fromName,
      priority: envelope.priority,
      status: DeliveryStatus.delivered,
      timestamp: envelope.timestamp,
      isSos: envelope.type == EnvelopeType.sos,
      hops: envelope.hops,
      // File bytes stream in separately; path is filled by _onFileArrival.
      attachmentName: envelope.attachment?.name,
      attachmentSize: envelope.attachment?.size,
    );

    final existing =
        conversations.where((c) => c.id == envelope.fromId).toList();
    final Conversation convo;
    if (existing.isEmpty) {
      convo = Conversation(
        id: envelope.fromId,
        peerName:
            envelope.fromName.isEmpty ? 'Unknown device' : envelope.fromName,
        peerRole: envelope.fromRole,
        messages: [],
      );
      conversations.add(convo);
      _repo.upsertConversation(convo);
    } else {
      convo = existing.first;
    }

    convo.messages.add(message);
    convo.unreadCount += 1;
    _repo.insertMessage(convo.id, message);
    _repo.setUnread(convo.id, convo.unreadCount);
    // An incoming SOS must be impossible to miss.
    if (message.isSos) unawaited(AlarmService.sosReceivedAlert());
    notifyListeners();
  }

  // --------------------------------------------------------------------- SOS

  bool sosActive = false;
  DateTime? sosStartedAt;
  int sosReachedDevices = 0;
  String? sosLocation;
  String? _sosMessageId;
  Timer? _sosTimer;

  Future<void> activateSos() async {
    if (sosActive) return;
    sosActive = true;
    sosStartedAt = DateTime.now();
    sosReachedDevices = 0;
    sosLocation = null;
    _sosMessageId = 'sos-$deviceId-${DateTime.now().millisecondsSinceEpoch}';
    // Audio beacon: the phone sirens so rescuers can locate it by ear.
    unawaited(AlarmService.startSiren());
    notifyListeners();

    // Real GPS fix — satellites work without any network. Falls back to
    // a location-less SOS rather than delaying the broadcast forever.
    if (shareLocationInSos) {
      sosLocation = await LocationService.currentCoordinates();
      notifyListeners();
    }

    _engine?.send(MeshEnvelope(
      id: _sosMessageId!,
      type: EnvelopeType.sos,
      fromId: deviceId,
      fromName: profile.name,
      fromRole: profile.role,
      to: '*',
      body: sosLocation != null
          ? 'SOS from ${profile.name} — need immediate help. '
              'Location: $sosLocation'
          : 'SOS from ${profile.name} — need immediate help.',
      priority: MessagePriority.critical,
    ));

    // Demo mode: simulate the broadcast rippling outward through the mesh.
    if (simulationMode) {
      _sosTimer = Timer.periodic(const Duration(seconds: 2), (t) {
        sosReachedDevices =
            (sosReachedDevices + 1 + _rng.nextInt(2)).clamp(0, 24);
        notifyListeners();
      });
    }
  }

  void cancelSos() {
    _sosTimer?.cancel();
    _sosTimer = null;
    sosActive = false;
    _sosMessageId = null;
    unawaited(AlarmService.stop());
    notifyListeners();
  }

  // -------------------------------------------------------------------- seed

  Future<void> _seedData() async {
    DateTime ago(int minutes) =>
        DateTime.now().subtract(Duration(minutes: minutes));

    final seeded = [
      Conversation(
        id: 'c1',
        peerName: 'NDRF Team 3',
        peerRole: DeviceRole.rescuer,
        unreadCount: 2,
        messages: [
          MeshMessage(
            id: 'm1',
            text: 'We are trapped near the old bridge, water rising fast.',
            isMe: true,
            priority: MessagePriority.critical,
            status: DeliveryStatus.delivered,
            timestamp: ago(42),
            hops: 3,
          ),
          MeshMessage(
            id: 'm2',
            text: 'Received. Rescue boat dispatched to your location.',
            isMe: false,
            senderName: 'NDRF Team 3',
            priority: MessagePriority.critical,
            status: DeliveryStatus.delivered,
            timestamp: ago(35),
            hops: 3,
          ),
          MeshMessage(
            id: 'm3',
            text: 'ETA 20 minutes. Stay on high ground if possible.',
            isMe: false,
            senderName: 'NDRF Team 3',
            priority: MessagePriority.high,
            status: DeliveryStatus.delivered,
            timestamp: ago(33),
            hops: 3,
          ),
        ],
      ),
      Conversation(
        id: 'c2',
        peerName: 'Priya S',
        peerRole: DeviceRole.victim,
        unreadCount: 1,
        messages: [
          MeshMessage(
            id: 'm4',
            text: 'Need drinking water and food supplies at the school shelter.',
            isMe: false,
            senderName: 'Priya S',
            priority: MessagePriority.high,
            status: DeliveryStatus.delivered,
            timestamp: ago(58),
            hops: 2,
          ),
        ],
      ),
      Conversation(
        id: 'c3',
        peerName: 'Karthik M',
        peerRole: DeviceRole.victim,
        messages: [
          MeshMessage(
            id: 'm5',
            text: 'We are safe at the community hall.',
            isMe: false,
            senderName: 'Karthik M',
            priority: MessagePriority.medium,
            status: DeliveryStatus.delivered,
            timestamp: ago(130),
            hops: 1,
          ),
          MeshMessage(
            id: 'm6',
            text: 'Good to hear. Stay there until roads clear.',
            isMe: true,
            priority: MessagePriority.low,
            status: DeliveryStatus.stored,
            timestamp: ago(120),
          ),
        ],
      ),
    ];

    for (final convo in seeded) {
      await _repo.upsertConversation(convo);
      for (final m in convo.messages) {
        await _repo.insertMessage(convo.id, m);
      }
    }
  }

  @override
  void notifyListeners() {
    // Stream events can still be in flight when the UI tears down.
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _scanStopTimer?.cancel();
    _sosTimer?.cancel();
    if (sosActive) AlarmService.stop();
    _teardownMeshStack();
    super.dispose();
  }
}
