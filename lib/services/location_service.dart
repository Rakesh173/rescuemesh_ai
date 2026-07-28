import 'package:geolocator/geolocator.dart';

/// GPS coordinates for SOS broadcasts and chat location sharing.
///
/// GPS receivers work entirely offline — position comes from satellites,
/// not the network — which is exactly what a disaster app needs.
abstract final class LocationService {
  /// Returns "lat, lon" (5 decimals ≈ 1 m precision), or null when
  /// location is unavailable (permission denied, GPS off, no fix yet).
  static Future<String?> currentCoordinates() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return null;

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return null;
      }

      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 8),
        ),
      );
      return _format(position);
    } catch (_) {
      // Fresh fix timed out or failed — a slightly stale position is
      // far better than none in an emergency.
      try {
        final last = await Geolocator.getLastKnownPosition();
        return last == null ? null : _format(last);
      } catch (_) {
        return null;
      }
    }
  }

  static String _format(Position p) =>
      '${p.latitude.toStringAsFixed(5)}, ${p.longitude.toStringAsFixed(5)}';
}
