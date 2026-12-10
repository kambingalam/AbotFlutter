import 'package:abot_drivers/models/music_item.dart';
import 'package:abot_drivers/services/music_catalog_service.dart';
import 'package:flutter_test/flutter_test.dart';

MusicItem _song(String title, String artist, {int plays = 0}) => MusicItem(
      id: '$title|$artist',
      title: title,
      artist: artist,
      url: 'https://example.com/$title.mp3',
      source: MusicSource.audius,
      playCount: plays,
    );

void main() {
  group('Peringkat pencarian lagu', () {
    test('judul yang cocok persis di atas, lagu tidak relevan dibuang', () {
      final ranked = MusicCatalogService.rankSongs('putar lagu sunset drive', [
        _song('Morning Coffee', 'Lofi Cat', plays: 900000),
        _song('Sunset', 'Beach Band', plays: 10),
        _song('Sunset Drive', 'Night Rider', plays: 50),
      ]);
      expect(ranked.map((s) => s.title), ['Sunset Drive', 'Sunset']);
    });

    test('nama artis ikut dihitung', () {
      final ranked = MusicCatalogService.rankSongs('night rider', [
        _song('Highway', 'Night Rider'),
        _song('Rider', 'Someone'),
      ]);
      expect(ranked.first.title, 'Highway');
    });

    test('duplikat judul+artis hanya muncul sekali', () {
      final ranked = MusicCatalogService.rankSongs('sunset', [
        _song('Sunset', 'A'),
        _song('SUNSET!', 'a'),
      ]);
      expect(ranked, hasLength(1));
    });
  });

  group('Stasiun radio', () {
    Map<String, dynamic> station({
      String codec = 'MP3',
      int bitrate = 128,
      int hls = 0,
      String url = 'https://stream.example.id/live',
    }) =>
        {
          'stationuuid': 'abc',
          'name': 'Radio Contoh',
          'url_resolved': url,
          'codec': codec,
          'bitrate': bitrate,
          'hls': hls,
          'lastcheckok': 1,
          'tags': 'pop,indonesia,news',
          'state': 'Sumatera Utara',
        };

    test('MP3 128 kbps diterima dan ditandai live', () {
      final item = MusicCatalogService.stationFromJson(station())!;
      expect(item.live, isTrue);
      expect(item.detail, 'MP3 128 kbps · pop, indonesia');
      expect(item.toPlayCommand()['live'], 1);
    });

    test('HLS, codec lain, dan bitrate tinggi ditolak', () {
      expect(MusicCatalogService.stationFromJson(station(hls: 1)), isNull);
      expect(MusicCatalogService.stationFromJson(station(codec: 'OGG')), isNull);
      expect(MusicCatalogService.stationFromJson(station(bitrate: 320)), isNull);
      expect(MusicCatalogService.stationFromJson(station(url: 'rtsp://x')), isNull);
    });
  });

  test('perintah play memotong judul panjang dan menyertakan durasi', () {
    final item = MusicItem(
      id: 'x',
      title: 'A' * 80,
      artist: 'Artis',
      url: 'https://api.audius.co/v1/tracks/1/stream',
      source: MusicSource.audius,
      durationSec: 215,
    );
    final command = item.toPlayCommand();
    expect(command['t'], 'play');
    expect((command['title'] as String).length, 60);
    expect(command['dur'], 215);
    expect(command['live'], 0);
    expect(item.durationLabel, '3:35');
  });
}
