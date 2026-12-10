import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/tile_cache_service.dart';

/// Gaya peta yang bisa dipilih pengemudi (tombol layer di beranda).
///
/// - [MapStyle.standard]: MapTiler Streets (siang) / Dataviz Dark (malam)
///   bila key MapTiler diisi saat build; tanpa key memakai OpenStreetMap
///   standar dengan filter gelap bawaan flutter_map (`darkModeTileBuilder`).
/// - [MapStyle.humanitarian]: OSM Humanitarian (HOT, gaya lama, banyak ikon).
///   Bila server utama gagal, tile diambil dari OSM standar.
///
/// Key MapTiler TIDAK disimpan di kode. Isi lewat build:
///   flutter run --dart-define-from-file=dart_defines.json
/// dengan dart_defines.json (tidak di-commit) berisi {"MAPTILER_KEY": "..."}.
/// Paket gratis MapTiler hanya untuk non-komersial dan wajib atribusi
/// "© MapTiler © OpenStreetMap contributors".
///
/// Catatan kebijakan tile OSM: boleh untuk pemakaian wajar dengan
/// User-Agent yang jelas (ganti `userAgentPackageName` ke application ID asli
/// sebelum rilis) dan tidak boleh untuk unduhan massal/offline wilayah besar.
/// Untuk rilis luas, pertimbangkan penyedia tile ber-API key (MapTiler, Stadia).
enum MapStyle { standard, humanitarian }

class MapTiles {
  static const String _prefsKey = 'map.style';

  static const String _osmStandard =
      'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
  static const String _osmHumanitarian =
      'https://tile-a.openstreetmap.fr/hot/{z}/{x}/{y}.png';

  /// Key MapTiler dari --dart-define / --dart-define-from-file.
  static const String _mapTilerKey = String.fromEnvironment('MAPTILER_KEY');

  static bool get hasMapTiler => _mapTilerKey.isNotEmpty;

  static String _mapTiler(String mapId) =>
      'https://api.maptiler.com/maps/$mapId/256/{z}/{x}/{y}.png?key=$_mapTilerKey';

  /// TODO: ganti dengan application ID asli sebelum rilis.
  static const String userAgentPackageName = 'com.example.abot_drivers';

  /// User-Agent khusus server HOT: server openstreetmap.fr menolak
  /// "flutter_map (...)" (HTTP 500) sehingga peta HOT kosong.
  static const String _hotUserAgent =
      'ABOTDriver/1.0 (+https://github.com/kambingalam/AbotFlutter)';

  /// Server HOT hanya punya tile sampai zoom 18 (zoom 19 = HTTP 404);
  /// di atas itu tile zoom 18 diperbesar.
  static const int _hotMaxNativeZoom = 18;

  /// Gaya pilihan pengemudi, dipakai semua layar peta.
  static final ValueNotifier<MapStyle> preferred =
      ValueNotifier<MapStyle>(MapStyle.standard);

  static bool _loaded = false;

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;

    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_prefsKey);
    preferred.value = MapStyle.values.firstWhere(
      (style) => style.name == saved,
      orElse: () => MapStyle.standard,
    );
  }

  static Future<void> setPreferred(MapStyle style) async {
    preferred.value = style;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, style.name);
  }

  static String label(MapStyle style) {
    switch (style) {
      case MapStyle.standard:
        return 'Peta standar';
      case MapStyle.humanitarian:
        return 'Peta HOT (banyak ikon)';
    }
  }

  static String attribution(MapStyle style) {
    switch (style) {
      case MapStyle.standard:
        return hasMapTiler
            ? '© MapTiler © OpenStreetMap contributors'
            : '© OpenStreetMap contributors';
      case MapStyle.humanitarian:
        return '© OpenStreetMap contributors · HOT';
    }
  }

  static Color background(Brightness brightness) {
    return brightness == Brightness.dark
        ? const Color(0xFF1B1F24)
        : const Color(0xFFEEF1F5);
  }

  /// Lapisan tile untuk [FlutterMap], mengikuti gaya & tema aktif.
  static TileLayer layer(BuildContext context, {MapStyle? style}) {
    final selected = style ?? preferred.value;
    final dark = Theme.of(context).brightness == Brightness.dark;

    final String url;
    String? fallback;
    var invertForDark = dark;
    var provider = TileCacheService.tileProvider;
    int? maxNativeZoom;

    if (selected == MapStyle.humanitarian) {
      url = _osmHumanitarian;
      fallback = _osmStandard;
      provider = TileCacheService.tileProviderWithUserAgent(_hotUserAgent);
      maxNativeZoom = _hotMaxNativeZoom;
    } else if (hasMapTiler) {
      // MapTiler punya gaya gelap sendiri, jadi tidak perlu filter warna.
      url = _mapTiler(dark ? 'dataviz-dark' : 'streets-v2');
      invertForDark = false;
    } else {
      url = _osmStandard;
    }

    return TileLayer(
      key: ValueKey('$url|$dark'),
      urlTemplate: url,
      fallbackUrl: fallback,
      userAgentPackageName: userAgentPackageName,
      maxZoom: 19,
      maxNativeZoom: maxNativeZoom ?? 19,
      tileProvider: provider,
      tileBuilder: invertForDark ? darkModeTileBuilder : null,
    );
  }
}
