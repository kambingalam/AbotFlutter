import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/music_item.dart';

/// Katalog musik yang bisa dipilih di HP lalu diputar speaker ABOT:
///   - Audius: musik independen (gratis, tanpa API key).
///   - Radio Browser: stasiun radio internet Indonesia (lagu populer, legal).
///
/// Spotify/YouTube Music tidak bisa: tidak ada stream audio resmi yang boleh
/// diputar perangkat lain, dan ESP32-S3 tidak punya Bluetooth Classic.
class MusicCatalogService {
  MusicCatalogService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const String audiusApi = 'https://api.audius.co/v1';
  static const String audiusAppName = 'ABOT_DRIVER';

  /// Server cermin Radio Browser; dicoba berurutan bila satu gagal.
  static const List<String> radioHosts = [
    'de1.api.radio-browser.info',
    'fi1.api.radio-browser.info',
    'nl1.api.radio-browser.info',
  ];

  /// Codec yang bisa diputar ESP32-audioI2S di ABOT.
  static const Set<String> supportedCodecs = {'MP3', 'AAC', 'AAC+'};

  /// Bitrate di atas ini terlalu berat untuk Wi-Fi hotspot + decoder ESP32.
  static const int maxRadioBitrate = 192;

  static const Duration _timeout = Duration(seconds: 10);

  static const Map<String, String> _headers = {
    'User-Agent': 'AbotDriver/1.0 (com.example.abot_drivers)',
  };

  // ------------------------------------------------------------------
  // Audius
  // ------------------------------------------------------------------
  /// Cari lagu, lalu urutkan berdasarkan kecocokan judul/artis dan jumlah
  /// putar. Lagu yang tidak cocok dengan kata kunci dibuang.
  Future<List<MusicItem>> searchSongs(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return trendingSongs();

    final uri = Uri.parse('$audiusApi/tracks/search').replace(
      queryParameters: {
        'query': trimmed,
        'limit': '30',
        'app_name': audiusAppName,
      },
    );
    final items = await _fetchAudius(uri);
    return rankSongs(trimmed, items);
  }

  /// Lagu yang sedang ramai di Audius minggu ini.
  Future<List<MusicItem>> trendingSongs() async {
    final uri = Uri.parse('$audiusApi/tracks/trending').replace(
      queryParameters: {
        'time': 'week',
        'limit': '30',
        'app_name': audiusAppName,
      },
    );
    return _fetchAudius(uri);
  }

  Future<List<MusicItem>> _fetchAudius(Uri uri) async {
    final response = await _client.get(uri, headers: _headers).timeout(_timeout);
    if (response.statusCode != 200) {
      throw StateError('Audius HTTP ${response.statusCode}');
    }
    final decoded = jsonDecode(response.body);
    final data = decoded is Map<String, dynamic> ? decoded['data'] : null;
    if (data is! List) return [];

    final items = <MusicItem>[];
    for (final raw in data) {
      if (raw is! Map<String, dynamic>) continue;
      final item = trackFromAudiusJson(raw);
      if (item != null) items.add(item);
    }
    return items;
  }

  @visibleForTesting
  static MusicItem? trackFromAudiusJson(Map<String, dynamic> json) {
    final id = json['id']?.toString() ?? '';
    if (id.isEmpty) return null;
    if (json['is_streamable'] == false) return null;

    final user = json['user'];
    final artwork = json['artwork'];
    final genre = json['genre']?.toString() ?? '';

    return MusicItem(
      id: 'audius:$id',
      title: json['title']?.toString() ?? 'Tanpa judul',
      artist: user is Map ? (user['name']?.toString() ?? '') : '',
      url: '$audiusApi/tracks/$id/stream?app_name=$audiusAppName',
      source: MusicSource.audius,
      durationSec: _asInt(json['duration']),
      playCount: _asInt(json['play_count']),
      artworkUrl: artwork is Map ? artwork['150x150']?.toString() : null,
      detail: genre.isEmpty ? null : genre,
    );
  }

  // ------------------------------------------------------------------
  // Radio Indonesia (Radio Browser)
  // ------------------------------------------------------------------
  /// Stasiun radio Indonesia yang bisa diputar ABOT, diurutkan dari yang
  /// paling sering diputar. [query] menyaring nama stasiun.
  Future<List<MusicItem>> radioStations({String query = ''}) async {
    final params = {
      'countrycode': 'ID',
      'hidebroken': 'true',
      'order': 'clickcount',
      'reverse': 'true',
      'limit': '120',
      if (query.trim().isNotEmpty) 'name': query.trim(),
    };

    Object? lastError;
    for (final host in radioHosts) {
      try {
        final uri = Uri.https(host, '/json/stations/search', params);
        final response =
            await _client.get(uri, headers: _headers).timeout(_timeout);
        if (response.statusCode != 200) {
          lastError = StateError('Radio Browser HTTP ${response.statusCode}');
          continue;
        }
        final decoded = jsonDecode(response.body);
        if (decoded is! List) return [];

        final stations = <MusicItem>[];
        final seenNames = <String>{};
        for (final raw in decoded) {
          if (raw is! Map<String, dynamic>) continue;
          final station = stationFromJson(raw);
          if (station == null) continue;
          // Banyak stasiun terdaftar dua kali dengan nama sama.
          if (!seenNames.add(station.title.toLowerCase())) continue;
          stations.add(station);
        }
        return stations;
      } catch (error) {
        lastError = error;
      }
    }
    throw lastError ?? StateError('Radio Browser tidak bisa dihubungi');
  }

  /// Memberi tahu Radio Browser bahwa stasiun diputar (etika API mereka).
  Future<void> reportRadioClick(MusicItem station) async {
    if (station.source != MusicSource.radio) return;
    final uuid = station.id.replaceFirst('radio:', '');
    try {
      await _client
          .get(Uri.https(radioHosts.first, '/json/url/$uuid'), headers: _headers)
          .timeout(_timeout);
    } catch (_) {
      // Hanya statistik; abaikan bila gagal.
    }
  }

  @visibleForTesting
  static MusicItem? stationFromJson(Map<String, dynamic> json) {
    final uuid = json['stationuuid']?.toString() ?? '';
    final url = (json['url_resolved'] ?? json['url'])?.toString().trim() ?? '';
    final name = json['name']?.toString().trim() ?? '';
    if (uuid.isEmpty || name.isEmpty) return null;
    if (!url.startsWith('http://') && !url.startsWith('https://')) return null;
    if (_asInt(json['hls']) == 1) return null;
    if (json.containsKey('lastcheckok') && _asInt(json['lastcheckok']) != 1) {
      return null;
    }

    final codec = json['codec']?.toString().toUpperCase() ?? '';
    if (!supportedCodecs.contains(codec)) return null;

    final bitrate = _asInt(json['bitrate']) ?? 0;
    if (bitrate > maxRadioBitrate) return null;

    final tags = (json['tags']?.toString() ?? '')
        .split(',')
        .map((tag) => tag.trim())
        .where((tag) => tag.isNotEmpty)
        .take(2)
        .join(', ');
    final state = json['state']?.toString().trim() ?? '';

    final detailParts = <String>[
      bitrate > 0 ? '$codec $bitrate kbps' : codec,
      if (tags.isNotEmpty) tags,
    ];

    return MusicItem(
      id: 'radio:$uuid',
      title: name,
      artist: state.isNotEmpty ? state : 'Radio Indonesia',
      url: url,
      source: MusicSource.radio,
      playCount: _asInt(json['clickcount']),
      artworkUrl: json['favicon']?.toString(),
      detail: detailParts.join(' · '),
    );
  }

  // ------------------------------------------------------------------
  // Peringkat pencarian (sama dengan firmware 3.55.0 musicScore)
  // ------------------------------------------------------------------
  static const Set<String> _stopwords = {
    'lagu', 'musik', 'music', 'putar', 'putarkan', 'puterin', 'dong', 'ya',
    'yang', 'dari', 'by', 'feat', 'ft', 'the', 'dan', 'sama', 'nya', 'mau',
    'coba', 'tolong', 'song', 'official', 'audio',
  };

  @visibleForTesting
  static String normalize(String text) {
    return text
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .trim();
  }

  @visibleForTesting
  static List<String> tokens(String query) {
    return normalize(query)
        .split(' ')
        .where((word) => word.length >= 2 && !_stopwords.contains(word))
        .toList();
  }

  /// Skor kecocokan; null = tidak relevan (kurang dari separuh kata cocok).
  @visibleForTesting
  static double? score(String query, MusicItem item) {
    final words = tokens(query);
    final title = ' ${normalize(item.title)} ';
    final artist = ' ${normalize(item.artist)} ';

    var hits = 0;
    var value = 0.0;
    for (final word in words) {
      final inTitle = title.contains(' $word ');
      final inArtist = artist.contains(' $word ');
      if (inTitle || inArtist) hits++;
      if (inTitle) value += 3;
      if (inArtist) value += 3;
    }
    if (words.isNotEmpty && hits * 2 < words.length) return null;

    final phrase = normalize(query);
    if (phrase.length > 3 && title.contains(' $phrase ')) value += 6;
    if (words.isNotEmpty && hits == words.length) value += 4;

    final plays = (item.playCount ?? 0).toDouble();
    final popularity = math.min(3.0, math.log(plays + 1) / math.ln10 / 2);
    return value + popularity;
  }

  static List<MusicItem> rankSongs(String query, List<MusicItem> items) {
    final scored = <({MusicItem item, double score})>[];
    final seen = <String>{};
    for (final item in items) {
      final key = '${normalize(item.title)}|${normalize(item.artist)}';
      if (!seen.add(key)) continue;
      final value = score(query, item);
      if (value != null) scored.add((item: item, score: value));
    }
    scored.sort((a, b) => b.score.compareTo(a.score));
    return [for (final entry in scored) entry.item];
  }

  static int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '');
  }

  void dispose() => _client.close();
}
