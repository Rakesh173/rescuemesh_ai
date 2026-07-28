import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hive/hive.dart';
import 'package:rescuemesh_ai/data/app_database.dart';
import 'package:rescuemesh_ai/data/message_repository.dart';
import 'package:rescuemesh_ai/data/settings_store.dart';
import 'package:rescuemesh_ai/main.dart';
import 'package:rescuemesh_ai/models/models.dart';
import 'package:rescuemesh_ai/services/mesh_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<MeshService> buildService({String? dbPath}) async {
  final db = await AppDatabase.open(
    factory: databaseFactoryFfi,
    path: dbPath ?? inMemoryDatabasePath,
  );
  final service = MeshService(
    database: db,
    settings: await SettingsStore.open(),
  );
  await service.init();
  return service;
}

void main() {
  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    // No network in tests — fall back to default fonts.
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('rescuemesh_test');
    Hive.init(tempDir.path);
  });

  tearDown(() async {
    await Hive.deleteFromDisk();
    tempDir.deleteSync(recursive: true);
  });

  group('MeshService', () {
    test('AI classifier assigns priorities by urgency keywords', () async {
      final service = await buildService();
      expect(service.classify('Help, we are trapped!'),
          MessagePriority.critical);
      expect(service.classify('Need food and water'), MessagePriority.high);
      expect(service.classify('We are safe here'), MessagePriority.medium);
      expect(service.classify('Ok, thanks'), MessagePriority.low);
      service.dispose();
    });

    test('DTN lifecycle: stored while offline, delivered once the mesh '
        'comes up', () async {
      final service = await buildService();
      final convo = service.conversations.first;
      final before = convo.messages.length;

      // Mesh not started yet — the message must be stored (DTN), not lost.
      service.sendMessage(convo.id, 'Status update');
      expect(convo.messages.length, before + 1);
      expect(convo.messages.last.isMe, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(convo.messages.last.status, DeliveryStatus.stored);

      // Bring the mesh up: peers connect, the queue drains and the
      // far side acks delivery (P3 ack ≈ 3.6s + discovery ≈ 1s).
      await service.startScan();
      await Future<void>.delayed(const Duration(seconds: 6));
      expect(convo.messages.last.status, DeliveryStatus.delivered);
      expect(convo.messages.last.hops, greaterThan(0));
      service.dispose();
    });
  });

  group('Data layer', () {
    test('profile, settings and messages survive a restart', () async {
      final dbFile = '${tempDir.path}/persist.db';

      // First run: register, change a setting, send a message.
      final first = await buildService(dbPath: dbFile);
      first.login('Raakesh', DeviceRole.rescuer,
          emergencyContact: '9876543210');
      first.updateSetting(() => first.dtnEnabled = false);
      first.sendMessage('c3', 'Checking in from camp');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      first.dispose();

      // "Restart": a fresh service over the same stores.
      final second = await buildService(dbPath: dbFile);
      expect(second.isLoggedIn, isTrue);
      expect(second.profile.name, 'Raakesh');
      expect(second.profile.role, DeviceRole.rescuer);
      expect(second.dtnEnabled, isFalse);
      expect(
        second.conversationById('c3').messages.last.text,
        'Checking in from camp',
      );
      second.dispose();
    });

    test('switching to real mode purges demo data; demo mode restores it',
        () async {
      final dbFile = '${tempDir.path}/purge.db';
      final first = await buildService(dbPath: dbFile);
      expect(first.conversations, isNotEmpty); // demo seeds present

      // Real mode: every mock conversation must disappear.
      await first.setSimulationMode(false);
      expect(first.conversations, isEmpty);
      first.dispose();

      // Restart still in real mode: nothing mock came back from the DB.
      final second = await buildService(dbPath: dbFile);
      expect(second.simulationMode, isFalse);
      expect(second.conversations, isEmpty);

      // Back to demo mode: seeds return for the demo.
      await second.setSimulationMode(true);
      expect(second.conversations, isNotEmpty);
      second.dispose();
    });

    test('tapping a mesh device opens a chat keyed by its node id',
        () async {
      final service = await buildService();
      final device = MeshDevice(
        id: 'node-friend01',
        name: 'Maheshwaran',
        role: DeviceRole.rescuer,
        transport: MeshTransport.bluetooth,
        signalStrength: 0.9,
        hops: 1,
      );

      final id = service.openConversationWith(device);
      expect(id, 'node-friend01');
      expect(service.conversationById(id).peerName, 'Maheshwaran');

      // Tapping again reuses the same conversation.
      expect(service.openConversationWith(device), id);
      expect(
        service.conversations.where((c) => c.id == id),
        hasLength(1),
      );
      service.dispose();
    });

    test('mesh auto-starts after login — no manual scan needed', () async {
      final service = await buildService();
      service.login('Auto Tester', DeviceRole.victim);
      // Demo discovery finds the first peer within ~1s of auto-start.
      await Future<void>.delayed(const Duration(milliseconds: 2500));
      expect(service.devices, isNotEmpty);
      service.dispose();
    });

    test('reconnect restarts the radio cycle and re-finds peers', () async {
      final service = await buildService();
      service.login('Reconnect Tester', DeviceRole.victim);
      await Future<void>.delayed(const Duration(milliseconds: 2500));
      expect(service.devices, isNotEmpty);

      await service.reconnect();
      // Radio cycle restarted: peers drop, then discovery re-finds them.
      await Future<void>.delayed(const Duration(milliseconds: 2500));
      expect(service.devices, isNotEmpty);
      expect(service.isScanning, isTrue);
      service.dispose();
    });

    test('profile edits persist across a restart', () async {
      final dbFile = '${tempDir.path}/profile_edit.db';
      final first = await buildService(dbPath: dbFile);
      first.login('Old Name', DeviceRole.victim);
      await first.updateProfile(
        name: 'New Name',
        role: DeviceRole.rescuer,
        emergencyContact: '9000012345',
      );
      first.dispose();

      final second = await buildService(dbPath: dbFile);
      expect(second.profile.name, 'New Name');
      expect(second.profile.role, DeviceRole.rescuer);
      expect(second.profile.emergencyContact, '9000012345');
      second.dispose();
    });

    test('file message persists attachment details across a restart',
        () async {
      final dbFile = '${tempDir.path}/files.db';
      final first = await buildService(dbPath: dbFile);
      await first.sendFileMessage(
          'c1', '/fake/path/report.pdf', 'report.pdf', 1234567);
      final sent = first.conversationById('c1').messages.last;
      expect(sent.hasAttachment, isTrue);
      expect(sent.attachmentIsImage, isFalse);
      first.dispose();

      final second = await buildService(dbPath: dbFile);
      final restored = second.conversationById('c1').messages.last;
      expect(restored.attachmentName, 'report.pdf');
      expect(restored.attachmentSize, 1234567);
      expect(restored.attachmentPath, '/fake/path/report.pdf');
      second.dispose();
    });

    test('pending DTN queue is readable urgent-first after restart',
        () async {
      final dbFile = '${tempDir.path}/queue.db';
      final service = await buildService(dbPath: dbFile);
      service.sendMessage('c2', 'ok noted'); // P4
      service.sendMessage('c2', 'Injured person needs help'); // P1
      service.dispose(); // stops timers before delivery completes

      final db = await AppDatabase.open(
        factory: databaseFactoryFfi,
        path: dbFile,
      );
      final pending = await MessageRepository(db).pendingMessages();
      expect(pending.length, greaterThanOrEqualTo(2));
      // Urgent first: P1 must come before P4.
      final (conversationId, urgent) = pending.first;
      expect(conversationId, 'c2');
      expect(urgent.priority, MessagePriority.critical);
      await db.close();
    });
  });

  testWidgets('app boots to splash and moves to onboarding', (tester) async {
    // Real async (sqflite ffi isolates) must run outside the fake-async zone.
    final service = (await tester.runAsync(buildService))!;
    await tester.pumpWidget(RescueMeshApp(service: service));
    expect(find.text('RescueMesh AI'), findsOneWidget);

    // Splash auto-navigates after ~2.2s + 400ms transition.
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('Works without Internet'), findsOneWidget);
  });
}
