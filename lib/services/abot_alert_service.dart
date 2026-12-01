import 'dart:async';

import 'package:flutter/material.dart';

import 'abot_device_state.dart';
import 'background_service.dart';
import 'haptic_service.dart';
import 'trip_manager.dart';
import 'tts_service.dart';

/// Peringatan penting untuk pengemudi:
///  - baterai ABOT rendah (<= 20 %) dan kritis (<= 10 %), hanya bila sensor
///    BAT_SENSE di PCB terbaca (firmware >= 3.53.2, "bsrc":"adc");
///  - ABOT terputus saat trip berjalan (lebih dari [offlineGrace]) dan
///    pemberitahuan saat tersambung lagi;
///  - tiba di tujuan (pesan "arrived" dari ABOT atau GPS HP): suara, getar
///    dan notifikasi latar, juga saat aplikasi tidak sedang dibuka.
///
/// Disampaikan lewat banner/snackbar di aplikasi, getar, suara (TTS, hanya
/// saat trip) dan teks di notifikasi navigasi latar belakang.
class AbotAlertService {
  AbotAlertService({
    required this.device,
    required this.trip,
    required this.tts,
    required this.messengerKey,
  }) {
    device.addListener(_evaluate);
    trip.addListener(_evaluate);
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _evaluate());
  }

  static const int batteryLowPercent = 20;
  static const int batteryCriticalPercent = 10;

  /// Peringatan baterai aktif lagi setelah baterai naik ke nilai ini.
  static const int batteryRearmPercent = 25;

  /// Abaikan putus sesaat (WiFi ABOT pindah AP, broker reconnect, ...).
  static const Duration offlineGrace = Duration(seconds: 20);

  final AbotDeviceState device;
  final TripManager trip;
  final TtsService tts;
  final GlobalKey<ScaffoldMessengerState> messengerKey;

  Timer? _timer;
  bool _disposed = false;

  bool _lowAlerted = false;
  bool _criticalAlerted = false;

  DateTime? _downSince;
  bool _offlineAlerted = false;

  TripState? _lastTripState;

  bool get _tripActive => trip.state == TripState.active;

  void _evaluate() {
    if (_disposed) return;
    _checkArrival();
    _checkBattery();
    _checkConnection();
  }

  // ------------------------------------------------------------------
  // Tiba di tujuan
  // ------------------------------------------------------------------
  void _checkArrival() {
    final state = trip.state;
    final changed = state != _lastTripState;
    _lastTripState = state;
    if (!changed || state != TripState.arrived) return;

    final destination = trip.currentTrip?.destinationName ?? 'tujuan';
    debugPrint('[ALERT] Tiba di $destination (oleh ${trip.arrivedBy})');

    unawaited(HapticService.success());
    // speakArrived hanya bicara sekali per tujuan walau layar mengemudi /
    // ArrivedScreen juga memanggilnya.
    unawaited(tts.speakArrived(destination));
    BackgroundService.showArrived(destination);
  }

  // ------------------------------------------------------------------
  // Baterai
  // ------------------------------------------------------------------
  void _checkBattery() {
    final percent = device.batteryPercent;
    if (!device.batteryHasSensor || percent == null) return;

    if (percent >= batteryRearmPercent) {
      _lowAlerted = false;
      _criticalAlerted = false;
      return;
    }

    if (percent <= batteryCriticalPercent && !_criticalAlerted) {
      _criticalAlerted = true;
      _lowAlerted = true;
      _raise(
        message: 'Baterai ABOT kritis $percent%. ABOT bisa mati, segera isi daya.',
        spoken: 'Baterai ABOT tinggal $percent persen. Segera isi daya.',
        icon: Icons.battery_alert,
        color: Colors.red.shade700,
        notification: 'Baterai ABOT $percent%!',
      );
    } else if (percent <= batteryLowPercent && !_lowAlerted) {
      _lowAlerted = true;
      _raise(
        message: 'Baterai ABOT tinggal $percent%. Isi daya setelah trip ini.',
        spoken: 'Baterai ABOT tinggal $percent persen.',
        icon: Icons.battery_2_bar,
        color: Colors.orange.shade800,
        notification: 'Baterai ABOT $percent%',
      );
    }
  }

  // ------------------------------------------------------------------
  // Koneksi saat trip
  // ------------------------------------------------------------------
  void _checkConnection() {
    if (!_tripActive) {
      // Di luar trip cukup chip status di beranda.
      _downSince = null;
      if (_offlineAlerted) {
        _offlineAlerted = false;
        _clearBanner();
      }
      return;
    }

    final status = device.status;
    final down = status == AbotLinkStatus.offline ||
        status == AbotLinkStatus.stale ||
        status == AbotLinkStatus.disconnected ||
        status == AbotLinkStatus.authFailed;

    if (!down) {
      _downSince = null;
      if (_offlineAlerted && status == AbotLinkStatus.online) {
        _offlineAlerted = false;
        _clearBanner();
        _raise(
          message: 'ABOT terhubung lagi.',
          spoken: 'ABOT terhubung lagi.',
          icon: Icons.check_circle,
          color: Colors.green.shade700,
          persistent: false,
          vibrate: false,
        );
      }
      return;
    }

    final since = _downSince ??= DateTime.now();
    if (_offlineAlerted || DateTime.now().difference(since) < offlineGrace) {
      return;
    }

    _offlineAlerted = true;
    final phoneSide = status == AbotLinkStatus.disconnected;
    _raise(
      message: phoneSide
          ? 'HP tidak tersambung ke server ABOT. Cek internet HP.'
          : (status == AbotLinkStatus.authFailed
              ? 'ABOT menolak token. Navigasi di ABOT berhenti.'
              : 'ABOT terputus. Navigasi tetap jalan di HP.'),
      spoken: phoneSide
          ? 'Koneksi internet HP terputus dari ABOT.'
          : 'ABOT terputus. Navigasi tetap jalan di HP.',
      icon: Icons.link_off,
      color: Colors.red.shade700,
      persistent: true,
      notification: 'ABOT terputus',
    );
  }

  // ------------------------------------------------------------------
  // Penyampaian
  // ------------------------------------------------------------------
  void _raise({
    required String message,
    required String spoken,
    required IconData icon,
    required Color color,
    bool persistent = false,
    bool vibrate = true,
    String? notification,
  }) {
    debugPrint('[ALERT] $message');

    if (vibrate) unawaited(HapticService.vibrate());

    if (_tripActive) {
      unawaited(tts.speak(spoken, force: true));
      if (notification != null) BackgroundService.setAlertNote(notification);
    }

    final messenger = messengerKey.currentState;
    if (messenger == null) return;

    final content = Row(
      children: [
        Icon(icon, color: Colors.white),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            message,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );

    if (persistent) {
      messenger
        ..hideCurrentMaterialBanner()
        ..showMaterialBanner(
          MaterialBanner(
            backgroundColor: color,
            content: content,
            actions: [
              TextButton(
                onPressed: _clearBanner,
                child: const Text(
                  'TUTUP',
                  style: TextStyle(color: Colors.white),
                ),
              ),
            ],
          ),
        );
    } else {
      messenger.showSnackBar(
        SnackBar(
          backgroundColor: color,
          content: content,
          duration: const Duration(seconds: 6),
        ),
      );
    }
  }

  void _clearBanner() {
    messengerKey.currentState?.hideCurrentMaterialBanner();
    BackgroundService.setAlertNote(null);
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    device.removeListener(_evaluate);
    trip.removeListener(_evaluate);
  }
}
