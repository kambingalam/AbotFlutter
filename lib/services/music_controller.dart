import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/music_item.dart';
import 'abot_mqtt_service.dart';
import 'music_catalog_service.dart';

/// Status pemutar musik di speaker ABOT.
enum AbotMusicState { idle, loading, playing, paused }

/// Antrean lagu yang dipilih di HP dan diputar oleh speaker ABOT.
///
/// HP mengatur antrean: setiap lagu dikirim dengan {"t":"play",...}; firmware
/// 3.55.0 melapor {"t":"music","ev":"playing|paused|ended|failed|stopped"}.
/// Saat "ended" HP mengirim lagu berikutnya; saat "failed" lagu dilewati
/// (maksimal 3 kali beruntun).
class MusicController extends ChangeNotifier {
  MusicController(this._mqtt, {MusicCatalogService? catalog})
      : catalog = catalog ?? MusicCatalogService() {
    _messageSub = _mqtt.messages.listen(_onMessage);
  }

  static const int _maxFailStreak = 3;

  /// Bila ABOT tidak melapor "playing" dalam waktu ini, dianggap gagal.
  static const Duration loadTimeout = Duration(seconds: 25);

  final AbotMqttService _mqtt;
  final MusicCatalogService catalog;
  StreamSubscription<Map<String, dynamic>>? _messageSub;
  Timer? _loadTimer;

  List<MusicItem> _queue = const [];
  int _index = -1;
  int _failStreak = 0;

  AbotMusicState _state = AbotMusicState.idle;
  AbotMusicState get state => _state;

  String? _error;

  /// Pesan untuk pengemudi bila perintah gagal (null = tidak ada).
  String? get error => _error;

  /// Judul yang sedang diputar ABOT dari sumber lain (perintah suara).
  String? _externalTitle;
  String? get externalTitle => _externalTitle;

  MusicItem? get current =>
      (_index >= 0 && _index < _queue.length) ? _queue[_index] : null;

  bool get hasNext => current != null && !current!.live && _index + 1 < _queue.length;
  bool get hasPrevious => current != null && !current!.live && _index > 0;
  bool get isActive => _state != AbotMusicState.idle;

  /// Putar [items] mulai dari [index]; sisa daftar menjadi antrean.
  void playQueue(List<MusicItem> items, int index) {
    if (index < 0 || index >= items.length) return;
    final picked = items[index];
    // Radio tidak punya "lagu berikutnya": antreannya hanya stasiun itu.
    _queue = picked.live ? [picked] : List.unmodifiable(items);
    _index = picked.live ? 0 : index;
    _failStreak = 0;
    _playCurrent();
    if (picked.live) unawaited(catalog.reportRadioClick(picked));
  }

  void next() {
    if (!hasNext) {
      stop();
      return;
    }
    _index++;
    _playCurrent();
  }

  void previous() {
    if (!hasPrevious) return;
    _index--;
    _playCurrent();
  }

  void togglePause() {
    if (_state == AbotMusicState.idle) {
      if (current != null) _playCurrent();
      return;
    }
    final pausing = _state == AbotMusicState.playing;
    if (!_send({'t': 'music_ctl', 'cmd': pausing ? 'pause' : 'resume'})) return;
    _state = pausing ? AbotMusicState.paused : AbotMusicState.playing;
    notifyListeners();
  }

  void stop() {
    _loadTimer?.cancel();
    _send({'t': 'music_ctl', 'cmd': 'stop'});
    _state = AbotMusicState.idle;
    notifyListeners();
  }

  void clearError() {
    if (_error == null) return;
    _error = null;
    notifyListeners();
  }

  void _playCurrent() {
    final item = current;
    if (item == null) return;
    _error = null;
    _externalTitle = null;
    if (!_send(item.toPlayCommand())) {
      _state = AbotMusicState.idle;
      notifyListeners();
      return;
    }
    _state = AbotMusicState.loading;
    _loadTimer?.cancel();
    _loadTimer = Timer(loadTimeout, _onLoadTimeout);
    notifyListeners();
  }

  void _onLoadTimeout() {
    if (_state != AbotMusicState.loading) return;
    _handleFailure('ABOT belum bisa memutar "${current?.title ?? 'lagu'}"');
  }

  void _handleFailure(String message) {
    _loadTimer?.cancel();
    _failStreak++;
    if (hasNext && _failStreak < _maxFailStreak) {
      _index++;
      _playCurrent();
      return;
    }
    _error = '$message. Coba lagu atau stasiun lain.';
    _state = AbotMusicState.idle;
    notifyListeners();
  }

  bool _send(Map<String, dynamic> command) {
    try {
      _mqtt.publishJson(command, requireAuthentication: true);
      return true;
    } on StateError catch (error) {
      _error = 'ABOT belum terhubung (${error.message}).';
      notifyListeners();
      return false;
    }
  }

  void _onMessage(Map<String, dynamic> message) {
    final type = message['t']?.toString();

    if (type == 'nack' && _state == AbotMusicState.loading) {
      _handleFailure('ABOT menolak link (${message['why'] ?? 'tidak valid'})');
      return;
    }
    if (type != 'music') return;

    final event = message['ev']?.toString();
    final fromApp = message['app'] == 1 || message['app'] == true;

    if (!fromApp) {
      // ABOT memutar lagu dari perintah suara: tampilkan saja, antrean HP berhenti.
      if (event == 'playing') {
        _externalTitle = message['title']?.toString();
        _queue = const [];
        _index = -1;
        _state = AbotMusicState.playing;
      } else if (event == 'paused') {
        _state = AbotMusicState.paused;
      } else {
        _externalTitle = null;
        _state = AbotMusicState.idle;
      }
      notifyListeners();
      return;
    }

    switch (event) {
      case 'playing':
        _loadTimer?.cancel();
        _failStreak = 0;
        _state = AbotMusicState.playing;
        notifyListeners();
        break;
      case 'paused':
        _state = AbotMusicState.paused;
        notifyListeners();
        break;
      case 'ended':
        if (hasNext) {
          next();
        } else {
          _state = AbotMusicState.idle;
          notifyListeners();
        }
        break;
      case 'failed':
        _handleFailure('Lagu "${current?.title ?? ''}" gagal diputar');
        break;
      case 'stopped':
        _loadTimer?.cancel();
        _state = AbotMusicState.idle;
        notifyListeners();
        break;
    }
  }

  @override
  void dispose() {
    _loadTimer?.cancel();
    _messageSub?.cancel();
    catalog.dispose();
    super.dispose();
  }
}
