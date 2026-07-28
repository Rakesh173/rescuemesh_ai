import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

/// Android foreground service that keeps the mesh receiving while the
/// app is in the background or the screen is off.
///
/// Without it, Android suspends the process minutes after the user
/// switches away and the radios go silent. A persistent "RescueMesh
/// active" notification tells the OS this process is doing
/// connected-device work and must stay alive — the same approach mesh
/// apps like Briar use.
///
/// Hard limit (OS-level, not fixable in-app): if the user force-kills
/// the app, no process exists to listen on the radios. The mesh design
/// covers that case — other nodes store-carry-forward, and everything
/// syncs automatically when the app reopens.
abstract final class MeshForegroundService {
  static bool _initialized = false;

  static Future<void> start() async {
    if (!Platform.isAndroid) return;
    try {
      if (!_initialized) {
        FlutterForegroundTask.init(
          androidNotificationOptions: AndroidNotificationOptions(
            channelId: 'rescuemesh_mesh_service',
            channelName: 'Mesh network',
            channelDescription:
                'Keeps RescueMesh receiving messages in the background',
            onlyAlertOnce: true,
          ),
          iosNotificationOptions:
              const IOSNotificationOptions(showNotification: false),
          foregroundTaskOptions: ForegroundTaskOptions(
            eventAction: ForegroundTaskEventAction.nothing(),
          ),
        );
        _initialized = true;
      }

      if (await FlutterForegroundTask.isRunningService) return;
      final result = await FlutterForegroundTask.startService(
        serviceTypes: [ForegroundServiceTypes.connectedDevice],
        notificationTitle: 'RescueMesh is active',
        notificationText:
            'Connected to the mesh — messages arrive even in background',
      );
      if (result is ServiceRequestFailure) {
        debugPrint('Foreground service failed to start: ${result.error}');
      }
    } catch (e) {
      // Never let background-keepalive problems break the mesh itself.
      debugPrint('Foreground service unavailable: $e');
    }
  }

  static Future<void> stop() async {
    if (!Platform.isAndroid) return;
    try {
      if (await FlutterForegroundTask.isRunningService) {
        await FlutterForegroundTask.stopService();
      }
    } catch (e) {
      debugPrint('Foreground service stop failed: $e');
    }
  }
}
