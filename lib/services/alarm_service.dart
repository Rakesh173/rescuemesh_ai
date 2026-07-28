import 'package:flutter/foundation.dart';
import 'package:flutter_ringtone_player/flutter_ringtone_player.dart';

/// Audible emergency signalling using the phone's system alarm sounds.
///
/// - Sender: a looping siren while SOS is active, so rescuers can locate
///   the person by ear (the phone becomes an audio beacon).
/// - Receiver: a one-shot alarm when an SOS arrives, so it cannot be
///   missed among normal notifications.
abstract final class AlarmService {
  static final _player = FlutterRingtonePlayer();

  /// Loud looping siren on the alarm audio stream (rings even when the
  /// media volume is down).
  static Future<void> startSiren() async {
    try {
      await _player.playAlarm(volume: 1.0, looping: true, asAlarm: true);
    } catch (e) {
      debugPrint('AlarmService: siren unavailable ($e)');
    }
  }

  /// One-shot alarm for an incoming SOS.
  static Future<void> sosReceivedAlert() async {
    try {
      await _player.playAlarm(volume: 1.0, looping: false, asAlarm: true);
    } catch (e) {
      debugPrint('AlarmService: alert unavailable ($e)');
    }
  }

  static Future<void> stop() async {
    try {
      await _player.stop();
    } catch (e) {
      debugPrint('AlarmService: stop failed ($e)');
    }
  }
}
