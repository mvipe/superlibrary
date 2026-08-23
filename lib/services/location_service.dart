import 'package:geolocator/geolocator.dart';

/// Thin wrapper around geolocator that turns every failure into a plain
/// sentence we can show the member, instead of an exception.
class LocationResult {
  final Position? position;
  final String? error;
  const LocationResult({this.position, this.error});

  bool get ok => position != null;
}

class LocationService {
  LocationService._();
  static final instance = LocationService._();

  Future<LocationResult> current() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        return const LocationResult(
            error: 'Location is switched off. Turn on GPS and try again.');
      }

      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied) {
        return const LocationResult(
            error: 'Location permission is needed to mark attendance.');
      }
      if (perm == LocationPermission.deniedForever) {
        return const LocationResult(
            error: 'Location access is blocked. Allow it for SuperLibrary in '
                'your phone settings, then try again.');
      }

      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 20),
        ),
      );
      return LocationResult(position: pos);
    } catch (_) {
      return LocationResult(
          error: 'Could not read your location. Move to an open area and '
              'try again.');
    }
  }
}
