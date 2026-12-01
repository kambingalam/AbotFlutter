import 'dart:async';

import 'package:flutter/foundation.dart';

import 'abot_mqtt_service.dart';

/// Level log firmware: abotLog("INFO"|"WARN"|"ERR", ...).
enum AbotLogLevel { info, warn, error, other }

class AbotLogLine {
  AbotLogLine({
    required this.level,
    required this.levelName,
    required this.message,
    required this.receivedAt,
  });

  final AbotLogLevel level;

  /// Teks level asli dari firmware (mis. "INFO").
  final String levelName;
  final String message;

  /// Waktu diterima HP. Firmware mengirim log berkelompok tiap ~5 detik
  /// tanpa jam, jadi ini perkiraan waktu kejadian.
  final DateTime receivedAt;

  /// Format firmware: "LEVEL|pesan" (abot_helpers.h abotLog/flushLogRing).
  static AbotLogLine parse(String raw, DateTime at) {
    final bar = raw.indexOf('|');
    final levelName = bar > 0 ? raw.substring(0, bar).trim() : '';
    final message = bar > 0 ? raw.substring(bar + 1).trim() : raw.trim();

    final level = switch (levelName.toUpperCase()) {
      'INFO' => AbotLogLevel.info,
      'WARN' || 'WARNING' => AbotLogLevel.warn,
      'ERR' || 'ERROR' => AbotLogLevel.error,
      _ => AbotLogLevel.other,
    };

    return AbotLogLine(
      level: level,
      levelName: levelName.isEmpty ? '-' : levelName.toUpperCase(),
      message: message,
      receivedAt: at,
    );
  }
}

/// Mengumpulkan log ABOT ({"t":"log","l":"LEVEL|pesan"}) dari MQTT.
///
/// Firmware menyimpan maksimal 20 baris di ring buffer dan mengirimnya saat
/// HP terhubung; log sebelum aplikasi tersambung tidak bisa diambil ulang.
/// Disimpan di memori saja (hilang saat aplikasi ditutup).
class AbotLogService extends ChangeNotifier {
  AbotLogService(this._mqtt) {
    _sub = _mqtt.messages.listen(_onMessage);
  }

  static const int maxLines = 500;

  final AbotMqttService _mqtt;
  StreamSubscription<Map<String, dynamic>>? _sub;

  final List<AbotLogLine> _lines = <AbotLogLine>[];

  /// Urut dari terlama ke terbaru.
  List<AbotLogLine> get lines => List.unmodifiable(_lines);

  int get warningCount =>
      _lines.where((l) => l.level == AbotLogLevel.warn).length;
  int get errorCount =>
      _lines.where((l) => l.level == AbotLogLevel.error).length;

  void clear() {
    _lines.clear();
    notifyListeners();
  }

  /// Teks polos untuk disalin / dilampirkan di laporan.
  String exportText({AbotLogLevel? only}) {
    String two(int n) => n.toString().padLeft(2, '0');
    final buffer = StringBuffer();
    for (final line in _lines) {
      if (only != null && line.level != only) continue;
      final t = line.receivedAt;
      buffer.writeln(
        '${t.year}-${two(t.month)}-${two(t.day)} '
        '${two(t.hour)}:${two(t.minute)}:${two(t.second)} '
        '[${line.levelName}] ${line.message}',
      );
    }
    return buffer.toString();
  }

  void _onMessage(Map<String, dynamic> m) {
    if (m['t']?.toString() != 'log') return;
    final raw = m['l']?.toString();
    if (raw == null || raw.trim().isEmpty) return;

    _lines.add(AbotLogLine.parse(raw, DateTime.now()));
    if (_lines.length > maxLines) {
      _lines.removeRange(0, _lines.length - maxLines);
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
