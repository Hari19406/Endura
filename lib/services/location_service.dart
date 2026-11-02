/// LocationService — resolves the device's current coordinates into a short
/// "City, Region" label for display only (the pre-run weather card). Never
/// required by any core flow: every failure mode (no permission, location
/// services off, no network, geocoder returns nothing, timeout) resolves to
/// null so the caller falls back to a generic placeholder instead of
/// blocking or crashing.
library;

import 'package:geocoding/geocoding.dart' as geocoding;

import 'weather_service.dart';

class LocationService {
  const LocationService._();

  static Future<String?> getCurrentLocationLabel({
    Duration timeout = const Duration(seconds: 4),
  }) async {
    try {
      final position = await WeatherService.getLocation();
      if (position == null) return null;

      final placemarks = await geocoding
          .placemarkFromCoordinates(position.latitude, position.longitude)
          .timeout(timeout);
      if (placemarks.isEmpty) return null;

      final place = placemarks.first;
      final city = place.locality?.trim();
      final region = (place.administrativeArea ?? place.subAdministrativeArea)
          ?.trim();

      if (city != null &&
          city.isNotEmpty &&
          region != null &&
          region.isNotEmpty) {
        return '$city, $region';
      }
      if (city != null && city.isNotEmpty) return city;
      if (region != null && region.isNotEmpty) return region;
      return null;
    } catch (_) {
      return null;
    }
  }

  /// The device's current city and country, for the Edit Profile "Use my
  /// location" button. Only these two names leave this method — never the
  /// coordinates. [countryCode] is ISO 3166-1 alpha-2 (locale-independent).
  /// Null on any failure (no permission, services off, no network, timeout).
  static Future<({String? city, String? country, String? countryCode})?>
  getCurrentCityAndCountry({
    Duration timeout = const Duration(seconds: 6),
  }) async {
    try {
      final position = await WeatherService.getLocation();
      if (position == null) return null;
      final placemarks = await geocoding
          .placemarkFromCoordinates(position.latitude, position.longitude)
          .timeout(timeout);
      if (placemarks.isEmpty) return null;
      final place = placemarks.first;
      String? clean(String? s) =>
          (s == null || s.trim().isEmpty) ? null : s.trim();
      final city = clean(place.locality) ?? clean(place.subAdministrativeArea);
      final country = clean(place.country);
      final code = clean(place.isoCountryCode);
      if (city == null && country == null && code == null) return null;
      return (city: city, country: country, countryCode: code);
    } catch (_) {
      return null;
    }
  }

  /// City name (locality) for a past run's coordinates — used on share
  /// cards, which show the city only, never raw coordinates. Null on any
  /// failure.
  static Future<String?> cityForCoordinates(
    double lat,
    double lng, {
    Duration timeout = const Duration(seconds: 4),
  }) async {
    try {
      final placemarks = await geocoding
          .placemarkFromCoordinates(lat, lng)
          .timeout(timeout);
      if (placemarks.isEmpty) return null;
      final place = placemarks.first;
      final city = (place.locality?.trim().isNotEmpty ?? false)
          ? place.locality!.trim()
          : place.subAdministrativeArea?.trim();
      return (city == null || city.isEmpty) ? null : city;
    } catch (_) {
      return null;
    }
  }

  /// Session cache for [placeForCoordinates], keyed by coordinates rounded to
  /// ~100 m, so a scrolling list geocodes each start point once.
  static final Map<String, Future<String?>> _placeCache = {};

  /// "Adyar, Tamil Nadu"-style label (neighbourhood or city, then region)
  /// for a past run's start point, as Strava shows under the athlete name.
  /// Display only, never the coordinates. Null on any failure. A failed
  /// lookup isn't cached, so it is retried the next time it's asked for.
  static Future<String?> placeForCoordinates(
    double lat,
    double lng, {
    Duration timeout = const Duration(seconds: 4),
  }) {
    final key = '${lat.toStringAsFixed(3)},${lng.toStringAsFixed(3)}';
    return _placeCache[key] ??= _lookupPlace(lat, lng, timeout).then((label) {
      if (label == null) _placeCache.remove(key);
      return label;
    });
  }

  static Future<String?> _lookupPlace(
    double lat,
    double lng,
    Duration timeout,
  ) async {
    try {
      final placemarks = await geocoding
          .placemarkFromCoordinates(lat, lng)
          .timeout(timeout);
      if (placemarks.isEmpty) return null;
      final place = placemarks.first;
      String? clean(String? s) =>
          (s == null || s.trim().isEmpty) ? null : s.trim();
      final area = clean(place.subLocality) ?? clean(place.locality);
      final region =
          clean(place.administrativeArea) ?? clean(place.subAdministrativeArea);
      if (area != null && region != null && area != region) {
        return '$area, $region';
      }
      return area ?? region;
    } catch (_) {
      return null;
    }
  }
}
