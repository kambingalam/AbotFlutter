import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../config/app_config.dart';
import '../models/place.dart';

/// Pencarian tempat yang mengutamakan lokasi sekitar (mirip Google Maps).
///
/// Beberapa permintaan Photon dijalankan bersamaan:
///   1–3. dibatasi kotak ±5 km, ±16 km, dan ±50 km di sekitar posisi
///        (Photon mengurutkan isi kotak menurut popularitas, jadi kotak kecil
///        perlu agar tempat dekat yang kurang terkenal tetap terambil),
///   4.   pencarian umum dengan bias lokasi (untuk tempat di luar kota).
/// Hasil digabung, duplikat dibuang, lalu diurutkan dari yang terdekat.
/// Bila posisi GPS belum ada, titik tengah Medan ([AppConfig]) dipakai.
class SearchService {
  static const String _photonUrl = 'https://photon.komoot.io/api';
  static const String _nominatimUrl =
      'https://nominatim.openstreetmap.org/search';

  /// ±0,45° ≈ 50 km di sekitar khatulistiwa (juga dipakai Nominatim).
  static const double _localRadiusDeg = 0.45;

  /// Kotak pencarian lokal bertingkat (derajat) dan jumlah hasil per kotak.
  static const List<({double radius, int limit})> _localTiers = [
    (radius: 0.05, limit: 15),
    (radius: 0.15, limit: 15),
    (radius: _localRadiusDeg, limit: 10),
  ];

  /// Batas jumlah hasil yang ditampilkan.
  static const int _maxResults = 25;

  /// Dua tempat bernama sama dalam jarak ini dianggap duplikat.
  static const double _duplicateKm = 0.25;

  static const Duration _timeout = Duration(seconds: 8);

  /// Photon & Nominatim menolak User-Agent bawaan Dart ("Dart/x (dart:io)")
  /// dengan HTTP 403, jadi app wajib mengirim identitas sendiri.
  /// TODO: samakan dengan application ID asli sebelum rilis.
  static const Map<String, String> _headers = {
    'User-Agent': 'AbotDriver/1.0 (com.example.abot_drivers)',
  };

  Future<List<Place>> search(
    String query, {
    double? nearLat,
    double? nearLon,
  }) async {
    final trimmed = query.trim();
    if (trimmed.length < 3) return [];

    final lat = nearLat ?? AppConfig.defaultLat;
    final lon = nearLon ?? AppConfig.defaultLon;

    final responses = await Future.wait([
      for (final tier in _localTiers)
        _safe(() => _searchPhoton(trimmed, lat, lon, radius: tier.radius, limit: tier.limit)),
      _safe(() => _searchPhoton(trimmed, lat, lon)),
    ]);

    var merged = _mergeByDistance([for (final list in responses) ...list], lat, lon);
    if (merged.isNotEmpty) return merged.take(_maxResults).toList();

    final fallback = await _safe(() => _searchNominatim(trimmed, lat, lon));
    merged = _mergeByDistance(fallback, lat, lon);
    return merged;
  }

  Future<List<Place>> _safe(Future<List<Place>> Function() request) async {
    try {
      return await request();
    } catch (error) {
      debugPrint('[SEARCH] error: $error');
      return const [];
    }
  }

  /// Hitung jarak, buang duplikat, urutkan dari yang terdekat.
  List<Place> _mergeByDistance(List<Place> places, double lat, double lon) {
    final withDistance = places
        .map((p) => p.withDistance(distanceKm(lat, lon, p.lat, p.lon)))
        .toList()
      ..sort((a, b) => a.distanceKm!.compareTo(b.distanceKm!));

    final unique = <Place>[];
    for (final place in withDistance) {
      final name = (place.shortName ?? place.displayName).toLowerCase().trim();
      final duplicate = unique.any((kept) {
        final keptName = (kept.shortName ?? kept.displayName).toLowerCase().trim();
        return keptName == name &&
            distanceKm(kept.lat, kept.lon, place.lat, place.lon) < _duplicateKm;
      });
      if (!duplicate) unique.add(place);
    }
    return unique;
  }

  /// [radius] (derajat) = batasi ke kotak di sekitar posisi;
  /// null = pencarian umum dengan bias lokasi.
  Future<List<Place>> _searchPhoton(
    String query,
    double lat,
    double lon, {
    double? radius,
    int limit = 10,
  }) async {
    // Catatan: Photon hanya mengenal lang default/en/de/fr/it; "id" ditolak
    // (HTTP 400), jadi parameter bahasa tidak dikirim.
    final params = <String, String>{
      'q': query,
      'limit': '$limit',
    };

    if (radius != null) {
      params['bbox'] = [
        lon - radius,
        lat - radius,
        lon + radius,
        lat + radius,
      ].map((v) => v.toStringAsFixed(4)).join(',');
    } else {
      params['lat'] = lat.toString();
      params['lon'] = lon.toString();
      // Lebih mementingkan jarak daripada popularitas tempat.
      params['location_bias_scale'] = '0.1';
      params['zoom'] = '12';
    }

    final uri = Uri.parse(_photonUrl).replace(queryParameters: params);
    final resp = await http.get(uri, headers: _headers).timeout(_timeout);
    if (resp.statusCode != 200) {
      debugPrint('[SEARCH] Photon HTTP ${resp.statusCode}');
      return const [];
    }

    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    final features = data['features'] as List? ?? const [];

    return features
        .map((f) => Place.fromPhoton(f as Map<String, dynamic>))
        .where((p) => p.displayName.isNotEmpty)
        .toList();
  }

  Future<List<Place>> _searchNominatim(String query, double lat, double lon) async {
    final uri = Uri.parse(_nominatimUrl).replace(queryParameters: {
      'q': query,
      'format': 'json',
      'limit': '10',
      'addressdetails': '1',
      'countrycodes': 'id',
      // Utamakan area sekitar tanpa menolak hasil di luar area.
      'viewbox': [
        lon - _localRadiusDeg,
        lat + _localRadiusDeg,
        lon + _localRadiusDeg,
        lat - _localRadiusDeg,
      ].map((v) => v.toStringAsFixed(4)).join(','),
      'bounded': '0',
    });

    final resp = await http.get(uri, headers: _headers).timeout(_timeout);

    if (resp.statusCode != 200) return const [];

    final data = jsonDecode(resp.body) as List;
    return data.map((item) {
      final m = item as Map<String, dynamic>;
      return Place(
        displayName: m['display_name'] as String? ?? '',
        shortName:
            (m['display_name'] as String? ?? '').split(',').first.trim(),
        lat: double.parse(m['lat'] as String),
        lon: double.parse(m['lon'] as String),
        type: m['type'] as String?,
      );
    }).toList();
  }

  /// Jarak garis lurus dua titik (km), rumus haversine.
  static double distanceKm(double lat1, double lon1, double lat2, double lon2) {
    const earthRadiusKm = 6371.0;
    double rad(double degrees) => degrees * math.pi / 180;

    final dLat = rad(lat2 - lat1);
    final dLon = rad(lon2 - lon1);
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(rad(lat1)) *
            math.cos(rad(lat2)) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);
    return earthRadiusKm * 2 * math.asin(math.sqrt(a));
  }
}
