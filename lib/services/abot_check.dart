import 'dart:async';

import 'abot_device_state.dart';
import 'abot_mqtt_service.dart';

/// Hasil tombol "Cek ABOT".
class AbotCheckResult {
  final bool ok;
  final String message;

  /// true bila pengguna perlu membuka Pengaturan (token kosong/ditolak).
  final bool needsSettings;

  const AbotCheckResult({
    required this.ok,
    required this.message,
    this.needsSettings = false,
  });
}

/// Sambungkan ke ABOT bila perlu, lalu kirim ping dan tunggu pong.
///
/// Dipakai oleh dock dan panel ABOT agar perilakunya sama.
Future<AbotCheckResult> runAbotCheck({
  required AbotDeviceState device,
  required AbotMqttService mqtt,
  Duration timeout = const Duration(seconds: 5),
}) async {
  if (device.status == AbotLinkStatus.noToken) {
    return const AbotCheckResult(
      ok: false,
      message: 'Isi token ABOT di Pengaturan dulu',
      needsSettings: true,
    );
  }

  if (!mqtt.isReady) {
    try {
      await device.connect();
    } catch (_) {
      final reason = device.lastError ?? 'tidak diketahui';
      return AbotCheckResult(
        ok: false,
        message: 'Gagal terhubung: $reason',
        needsSettings: device.status == AbotLinkStatus.authFailed,
      );
    }
  }

  if (!mqtt.isReady) {
    return const AbotCheckResult(
      ok: false,
      message: 'ABOT belum menjawab. Pastikan ABOT menyala & WiFi aktif',
    );
  }

  // Pasang penunggu pong sebelum ping dikirim agar jawaban cepat tidak lolos.
  final pong = mqtt.messages
      .firstWhere((message) => message['t']?.toString() == 'pong')
      .timeout(timeout);
  final sentAt = DateTime.now();

  try {
    mqtt.ping();
  } catch (error) {
    unawaited(pong.then((_) {}, onError: (_) {}));
    return AbotCheckResult(ok: false, message: 'Gagal kirim ping: $error');
  }

  try {
    await pong;
    final rtt = DateTime.now().difference(sentAt).inMilliseconds;
    return AbotCheckResult(ok: true, message: 'ABOT menjawab dalam $rtt ms');
  } on TimeoutException {
    return AbotCheckResult(
      ok: false,
      message: 'ABOT tidak menjawab (${timeout.inSeconds} dtk)',
    );
  } catch (error) {
    // Mis. stream pesan MQTT tertutup sebelum pong datang (StateError).
    return AbotCheckResult(ok: false, message: 'Koneksi ke ABOT terputus: $error');
  }
}
