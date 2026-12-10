/// Sumber lagu yang bisa diputar speaker ABOT.
enum MusicSource { audius, radio }

/// Satu lagu atau stasiun radio yang dipilih pengemudi di HP lalu diputar
/// oleh ABOT sendiri (ABOT mengunduh stream lewat Wi-Fi).
class MusicItem {
  const MusicItem({
    required this.id,
    required this.title,
    required this.artist,
    required this.url,
    required this.source,
    this.durationSec,
    this.playCount,
    this.artworkUrl,
    this.detail,
  });

  final String id;
  final String title;

  /// Nama artis (lagu) atau genre/kota (radio).
  final String artist;

  /// URL stream yang dibuka ABOT. Audius: endpoint /stream (redirect
  /// di-resolve oleh firmware). Radio: url_resolved dari Radio Browser.
  final String url;

  final MusicSource source;
  final int? durationSec;
  final int? playCount;
  final String? artworkUrl;

  /// Keterangan tambahan, mis. "MP3 128 kbps · pop".
  final String? detail;

  /// Radio tidak punya akhir lagu; ABOT menyambung ulang bila stream putus.
  bool get live => source == MusicSource.radio;

  String get durationLabel {
    final seconds = durationSec;
    if (seconds == null || seconds <= 0) return '';
    final minutes = seconds ~/ 60;
    final rest = (seconds % 60).toString().padLeft(2, '0');
    return '$minutes:$rest';
  }

  /// Perintah MQTT untuk firmware >= 3.55.0. Firmware lama tetap memutar URL
  /// dan mengabaikan field tambahan.
  Map<String, dynamic> toPlayCommand() {
    return {
      't': 'play',
      'url': url,
      'title': _limit(title, 60),
      'artist': _limit(artist, 40),
      'dur': durationSec ?? 0,
      'live': live ? 1 : 0,
    };
  }

  static String _limit(String text, int max) {
    final trimmed = text.trim();
    return trimmed.length <= max ? trimmed : trimmed.substring(0, max);
  }
}
