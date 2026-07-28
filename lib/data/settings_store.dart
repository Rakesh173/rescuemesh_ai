import 'dart:math';

import 'package:hive/hive.dart';

import '../models/models.dart';

/// Hive-backed key-value store for profile, session and feature toggles.
///
/// Hive is used for small fast-access data (per the tech stack);
/// message history lives in SQLite.
class SettingsStore {
  SettingsStore._(this._box);

  final Box<dynamic> _box;

  static Future<SettingsStore> open() async {
    final box = await Hive.openBox<dynamic>('settings');
    return SettingsStore._(box);
  }

  // ------------------------------------------------------------- session

  bool get isLoggedIn => _box.get('isLoggedIn', defaultValue: false) as bool;
  set isLoggedIn(bool v) => _box.put('isLoggedIn', v);

  /// Whether demo conversations have been seeded into SQLite already.
  bool get hasSeeded => _box.get('hasSeeded', defaultValue: false) as bool;
  set hasSeeded(bool v) => _box.put('hasSeeded', v);

  /// Stable random id identifying this device on the mesh,
  /// generated once on first launch.
  String get deviceId {
    var id = _box.get('deviceId') as String?;
    if (id == null) {
      final rng = Random();
      id = 'node-${List.generate(8, (_) => rng.nextInt(16).toRadixString(16)).join()}';
      _box.put('deviceId', id);
    }
    return id;
  }

  // ------------------------------------------------------------- profile

  UserProfile loadProfile() => UserProfile(
        name: _box.get('profile.name', defaultValue: 'User') as String,
        role: DeviceRole.values[
            _box.get('profile.role', defaultValue: 0) as int],
        emergencyContact:
            _box.get('profile.contact', defaultValue: '') as String,
      );

  Future<void> saveProfile(UserProfile profile) async {
    await _box.putAll({
      'profile.name': profile.name,
      'profile.role': profile.role.index,
      'profile.contact': profile.emergencyContact,
    });
  }

  // ------------------------------------------------------------- toggles

  bool _flag(String key, bool fallback) =>
      _box.get(key, defaultValue: fallback) as bool;

  bool get bluetoothMeshEnabled => _flag('bluetoothMesh', true);
  set bluetoothMeshEnabled(bool v) => _box.put('bluetoothMesh', v);

  bool get wifiDirectEnabled => _flag('wifiDirect', true);
  set wifiDirectEnabled(bool v) => _box.put('wifiDirect', v);

  bool get dtnEnabled => _flag('dtn', true);
  set dtnEnabled(bool v) => _box.put('dtn', v);

  bool get aiPrioritizationEnabled => _flag('aiPriority', true);
  set aiPrioritizationEnabled(bool v) => _box.put('aiPriority', v);

  bool get shareLocationInSos => _flag('sosLocation', true);
  set shareLocationInSos(bool v) => _box.put('sosLocation', v);

  /// Simulation mode drives the mesh with the demo transport instead of
  /// real radios — the default on emulators (real mesh needs hardware).
  bool get simulationMode => _flag('simulationMode', true);
  set simulationMode(bool v) => _box.put('simulationMode', v);
}
