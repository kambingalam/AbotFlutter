import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/place.dart';

/// Tujuan tetap yang bisa dipilih cepat dari beranda.
enum FavoriteKind { home, work }

extension FavoriteKindLabel on FavoriteKind {
  String get label {
    switch (this) {
      case FavoriteKind.home:
        return 'Rumah';
      case FavoriteKind.work:
        return 'Kantor';
    }
  }

  String get _prefsKey => 'favorite_place.$name';
}

/// Penyimpanan alamat Rumah dan Kantor di SharedPreferences.
class FavoritePlacesService {
  Future<Place?> get(FavoriteKind kind) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(kind._prefsKey);
    if (raw == null) return null;

    try {
      return Place.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<Map<FavoriteKind, Place?>> getAll() async {
    final result = <FavoriteKind, Place?>{};
    for (final kind in FavoriteKind.values) {
      result[kind] = await get(kind);
    }
    return result;
  }

  Future<void> set(FavoriteKind kind, Place place) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(kind._prefsKey, jsonEncode(place.toJson()));
  }

  Future<void> clear(FavoriteKind kind) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(kind._prefsKey);
  }
}
