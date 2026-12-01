import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'abot_mqtt_service.dart';

/// Jenis baris di riwayat obrolan.
enum ChatEntryKind {
  /// Ucapan pengemudi hasil STT ({"t":"stt_result","ok":1,"text":...}).
  driver,

  /// Jawaban AI ABOT ({"t":"llm_reply","ok":1,"text":...,"show":...}).
  abot,

  /// Catatan sistem: tidak terdengar, terlalu pendek, tanpa balasan, dll.
  note,
}

class ChatEntry {
  ChatEntry({
    required this.kind,
    required this.text,
    required this.time,
    this.show,
  });

  final ChatEntryKind kind;
  final String text;
  final DateTime time;

  /// Teks ringkas yang ditampilkan di layar OLED ABOT (field "show").
  final String? show;

  Map<String, dynamic> toJson() => {
        'k': kind.name,
        'x': text,
        't': time.millisecondsSinceEpoch,
        if (show != null) 's': show,
      };

  static ChatEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final kind = ChatEntryKind.values.where((k) => k.name == raw['k']);
    final text = raw['x'];
    final ms = raw['t'];
    if (kind.isEmpty || text is! String || ms is! int) return null;
    return ChatEntry(
      kind: kind.first,
      text: text,
      time: DateTime.fromMillisecondsSinceEpoch(ms),
      show: raw['s'] is String ? raw['s'] as String : null,
    );
  }
}

/// Riwayat obrolan pengemudi <-> ABOT dari pesan firmware 3.53.x.
///
/// Firmware tidak mengirim llm_reply untuk perintah lokal ("diam",
/// "volume naik", ...) atau saat AI gagal; ucapan tanpa jawaban ditandai
/// setelah [replyTimeout].
class AbotConversationService extends ChangeNotifier {
  AbotConversationService(this._mqtt) {
    _sub = _mqtt.messages.listen(_onMessage);
    unawaited(_load());
  }

  static const int maxEntries = 100;
  static const Duration replyTimeout = Duration(seconds: 30);
  static const String _prefsKey = 'abot_chat_history_v1';

  final AbotMqttService _mqtt;
  StreamSubscription<Map<String, dynamic>>? _sub;
  Timer? _replyTimer;
  bool _disposed = false;

  final List<ChatEntry> _entries = <ChatEntry>[];

  /// Urut dari terlama ke terbaru.
  List<ChatEntry> get entries => List.unmodifiable(_entries);

  /// true sejak ucapan pengemudi diterima sampai jawaban datang / timeout.
  bool get waitingReply => _replyTimer?.isActive ?? false;

  int _unread = 0;

  /// Jumlah jawaban ABOT yang belum dilihat di layar obrolan.
  int get unread => _unread;

  void markRead() {
    if (_unread == 0) return;
    _unread = 0;
    notifyListeners();
  }

  Future<void> clear() async {
    _entries.clear();
    _unread = 0;
    _replyTimer?.cancel();
    notifyListeners();
    await _save();
  }

  // ------------------------------------------------------------------
  // Pesan firmware
  // ------------------------------------------------------------------
  void _onMessage(Map<String, dynamic> m) {
    switch (m['t']?.toString()) {
      case 'stt_result':
        if (_isOk(m['ok'])) {
          final text = m['text']?.toString().trim() ?? '';
          if (text.isEmpty) return;
          _add(ChatEntry(kind: ChatEntryKind.driver, text: text, time: _now));
          _startReplyTimer();
        } else {
          _add(_note('ABOT kurang jelas mendengar, coba ulangi'));
        }
        break;

      case 'stt_skip':
        _add(_note(_skipReason(m['why']?.toString())));
        break;

      case 'llm_reply':
        if (!_isOk(m['ok'])) return;
        final text = m['text']?.toString().trim() ?? '';
        if (text.isEmpty) return;
        final show = m['show']?.toString().trim();
        _replyTimer?.cancel();
        _unread++;
        _add(ChatEntry(
          kind: ChatEntryKind.abot,
          text: text,
          time: _now,
          show: (show == null || show.isEmpty || show == text) ? null : show,
        ));
        break;
    }
  }

  void _startReplyTimer() {
    _replyTimer?.cancel();
    _replyTimer = Timer(replyTimeout, () {
      if (_disposed) return;
      _add(_note('Tanpa jawaban AI (perintah lokal atau AI gagal)'));
    });
  }

  static String _skipReason(String? why) {
    switch (why) {
      case 'too_short':
        return 'Rekaman terlalu pendek, tahan tombol TALK lebih lama';
      case 'too_quiet':
        return 'Suara terlalu pelan, bicara lebih dekat ke ABOT';
      case 'voice_task_off':
        return 'Fitur suara ABOT sedang tidak aktif';
      default:
        return 'Rekaman tidak diproses${why == null ? '' : ' ($why)'}';
    }
  }

  ChatEntry _note(String text) =>
      ChatEntry(kind: ChatEntryKind.note, text: text, time: _now);

  DateTime get _now => DateTime.now();

  static bool _isOk(Object? v) =>
      v == true || v == 1 || v == '1' || v == 'true';

  void _add(ChatEntry entry) {
    if (_disposed) return;
    _entries.add(entry);
    if (_entries.length > maxEntries) {
      _entries.removeRange(0, _entries.length - maxEntries);
    }
    notifyListeners();
    unawaited(_save());
  }

  // ------------------------------------------------------------------
  // Penyimpanan lokal (shared_preferences)
  // ------------------------------------------------------------------
  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null || _disposed) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;

      final saved = decoded
          .map(ChatEntry.fromJson)
          .whereType<ChatEntry>()
          .toList();

      // Pesan yang masuk sebelum _load selesai tetap di belakang.
      _entries.insertAll(0, saved);
      if (_entries.length > maxEntries) {
        _entries.removeRange(0, _entries.length - maxEntries);
      }
      notifyListeners();
    } catch (_) {
      // Riwayat rusak: abaikan, mulai kosong.
    }
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefsKey,
        jsonEncode(_entries.map((e) => e.toJson()).toList()),
      );
    } catch (_) {
      // Gagal simpan tidak boleh mengganggu aplikasi.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _replyTimer?.cancel();
    _sub?.cancel();
    super.dispose();
  }
}
