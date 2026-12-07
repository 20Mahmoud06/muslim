import 'dart:convert';

/// One validated, versioned location record committed under a single key.
class SavedLocationSnapshot {
  const SavedLocationSnapshot({
    required this.latitude,
    required this.longitude,
    required this.city,
    required this.source,
    required this.mode,
    required this.checkedAtMillis,
  });

  static const int currentSchemaVersion = 2;
  static const Set<String> validSources = {'manual', 'gps'};
  static const Set<String> validModes = {'automatic', 'fixed'};

  final double latitude;
  final double longitude;
  final String city;

  /// Location acquisition provenance, kept separate from the selected mode.
  final String source;

  /// Whether future checks may replace this location from device GPS.
  final String mode;
  final int checkedAtMillis;

  bool get isManual => mode == 'fixed';

  Map<String, dynamic> toJson() => {
    'version': currentSchemaVersion,
    'latitude': latitude,
    'longitude': longitude,
    'city': city,
    'source': source,
    'mode': mode,
    'checkedAtMillis': checkedAtMillis,
  };

  String encode() => jsonEncode(toJson());

  static SavedLocationSnapshot? decode(String? value) {
    if (value == null) return null;
    try {
      final decoded = jsonDecode(value);
      if (decoded is! Map<String, dynamic>) {
        return null;
      }
      final version = decoded['version'];
      if (version != 1 && version != currentSchemaVersion) return null;
      final latitude = decoded['latitude'];
      final longitude = decoded['longitude'];
      final city = decoded['city'];
      final source = decoded['source'];
      final mode = version == 1
          ? (source == 'manual' ? 'fixed' : 'automatic')
          : decoded['mode'];
      final checkedAtMillis = decoded['checkedAtMillis'];
      if (latitude is! num ||
          !latitude.isFinite ||
          latitude < -90 ||
          latitude > 90 ||
          longitude is! num ||
          !longitude.isFinite ||
          longitude < -180 ||
          longitude > 180 ||
          city is! String ||
          city.trim().isEmpty ||
          source is! String ||
          !validSources.contains(source) ||
          mode is! String ||
          !validModes.contains(mode) ||
          checkedAtMillis is! int ||
          checkedAtMillis < 0) {
        return null;
      }
      return SavedLocationSnapshot(
        latitude: latitude.toDouble(),
        longitude: longitude.toDouble(),
        city: city,
        source: source,
        mode: mode,
        checkedAtMillis: checkedAtMillis,
      );
    } catch (_) {
      return null;
    }
  }

  SavedLocationSnapshot copyWith({
    double? latitude,
    double? longitude,
    String? city,
    String? source,
    String? mode,
    int? checkedAtMillis,
  }) => SavedLocationSnapshot(
    latitude: latitude ?? this.latitude,
    longitude: longitude ?? this.longitude,
    city: city ?? this.city,
    source: source ?? this.source,
    mode: mode ?? this.mode,
    checkedAtMillis: checkedAtMillis ?? this.checkedAtMillis,
  );
}
