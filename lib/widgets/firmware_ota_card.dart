import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/abot_device_state.dart';
import '../services/haptic_service.dart';
import '../services/ota_service.dart';

/// Kartu update firmware. Seluruh logika ada di [OtaService]; widget ini
/// hanya menampilkan state dan meneruskan aksi pengguna.
class FirmwareOtaCard extends StatelessWidget {
  const FirmwareOtaCard({super.key});

  Future<void> _check(BuildContext context, OtaService ota) async {
    await HapticService.select();

    if (ota.phase == OtaPhase.failed || ota.phase == OtaPhase.success) {
      ota.reset();
    }

    await ota.checkForUpdate();
  }

  Future<void> _confirmAndStart(BuildContext context, OtaService ota) async {
    final manifest = ota.manifest;
    if (manifest == null) return;

    await HapticService.select();
    if (!context.mounted) return;

    final device = context.read<AbotDeviceState>();
    final checks = _requirements(device, manifest.minBattery);
    final blocked = checks.any((c) => c.blocking && !c.ok);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Update ke v${manifest.version}?'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Syarat:',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 4),
              for (final c in checks) _requirementRow(c),
              const SizedBox(height: 12),
              if (manifest.notes.isNotEmpty) ...[
                const Text(
                  'Yang baru:',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                for (final note in manifest.notes) Text('• $note'),
                const SizedBox(height: 12),
              ],
              const Text(
                'ABOT akan restart setelah update. Jangan matikan ABOT dan '
                'pastikan tidak sedang dalam perjalanan.',
              ),
              const SizedBox(height: 8),
              const Text(
                'Setelah menekan Update, tekan tombol ACTION di ABOT '
                'dalam 45 detik untuk menyetujui.',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              if (ota.isSimulated) ...[
                const SizedBox(height: 12),
                const Text(
                  'Mode simulasi: tidak ada firmware yang diunduh.',
                  style: TextStyle(fontStyle: FontStyle.italic),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: blocked
                ? null
                : () => Navigator.of(dialogContext).pop(true),
            child: const Text('Update'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await ota.startUpdate();
    }
  }

  /// Syarat update sesuai firmware 3.53.2 (c_comm.h ota_start):
  /// ABOT harus terhubung, tidak sedang trip, baterai >= min_battery bila
  /// sensor terbaca, dan tidak sedang memutar musik / merekam suara.
  List<_Requirement> _requirements(AbotDeviceState device, int minBattery) {
    final percent = device.batteryPercent;
    final hasSensor = device.batteryHasSensor && percent != null;

    return [
      _Requirement(
        label: device.isOnline ? 'ABOT terhubung' : 'ABOT belum terhubung',
        ok: device.isOnline,
        blocking: true,
      ),
      _Requirement(
        label: device.tripActive == true
            ? 'Trip masih berjalan — selesaikan dulu'
            : 'Tidak sedang trip',
        ok: device.tripActive != true,
        blocking: true,
      ),
      _Requirement(
        label: hasSensor
            ? 'Baterai $percent% (minimal $minBattery%)'
            : 'Baterai tidak diperiksa (tanpa sensor)',
        ok: percent == null || !device.batteryHasSensor || percent >= minBattery,
        blocking: true,
      ),
      _Requirement(
        label: device.musicRequested
            ? 'Musik mungkin masih diputar — hentikan dulu'
            : 'Tidak ada musik diputar',
        ok: !device.musicRequested,
        blocking: false,
      ),
    ];
  }

  Widget _requirementRow(_Requirement c) {
    final IconData icon;
    final Color color;
    if (c.ok) {
      icon = Icons.check_circle_rounded;
      color = Colors.green;
    } else if (c.blocking) {
      icon = Icons.cancel_rounded;
      color = Colors.red;
    } else {
      icon = Icons.warning_amber_rounded;
      color = Colors.orange;
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 6),
          Expanded(child: Text(c.label)),
        ],
      ),
    );
  }

  String _statusText(OtaService ota) {
    final percent = (ota.progress * 100).round();

    switch (ota.phase) {
      case OtaPhase.idle:
        final v = ota.currentVersion;
        return v == null
            ? 'Hubungkan ABOT lalu cek pembaruan'
            : 'Versi ABOT saat ini: v$v';
      case OtaPhase.checking:
        return 'Memeriksa pembaruan...';
      case OtaPhase.upToDate:
        return 'Firmware sudah yang terbaru (v${ota.currentVersion ?? '?'})';
      case OtaPhase.available:
        return 'Tersedia versi v${ota.manifest?.version ?? '?'}';
      case OtaPhase.starting:
        return 'Mengirim perintah update...';
      case OtaPhase.connectingWifi:
        return 'ABOT menyambung ke WiFi...';
      case OtaPhase.fetchingManifest:
        return ota.statusNote ?? 'ABOT mengambil info update...';
      case OtaPhase.downloading:
        return 'Mengunduh firmware: $percent%';
      case OtaPhase.verifying:
        return 'Memverifikasi firmware...';
      case OtaPhase.installing:
        return 'Memasang firmware...';
      case OtaPhase.rebooting:
        return 'ABOT mengunduh dan memasang update, lalu restart. '
            'Mohon tunggu sekitar 2 menit...';
      case OtaPhase.verifyingVersion:
        return 'Memverifikasi versi baru...';
      case OtaPhase.success:
        final base = 'Update berhasil — sekarang v${ota.currentVersion ?? '?'}';
        return ota.succeededInSimulation ? '$base (simulasi)' : base;
      case OtaPhase.failed:
        return ota.failure?.message ?? 'Update gagal';
    }
  }

  @override
  Widget build(BuildContext context) {
    final ota = context.watch<OtaService>();
    final colorScheme = Theme.of(context).colorScheme;
    final phase = ota.phase;

    final IconData icon;
    final Color iconColor;

    switch (phase) {
      case OtaPhase.success:
        icon = Icons.check_circle_rounded;
        iconColor = Colors.green;
        break;
      case OtaPhase.failed:
        icon = Icons.error_outline_rounded;
        iconColor = colorScheme.error;
        break;
      case OtaPhase.upToDate:
        icon = Icons.verified_rounded;
        iconColor = Colors.green;
        break;
      case OtaPhase.available:
        icon = Icons.system_update_alt_rounded;
        iconColor = colorScheme.primary;
        break;
      case OtaPhase.idle:
        icon = Icons.info_outline_rounded;
        iconColor = colorScheme.onSurfaceVariant;
        break;
      default:
        icon = Icons.sync_rounded;
        iconColor = colorScheme.primary;
    }

    final showProgress = ota.isRunning || ota.isChecking;
    final determinate = phase == OtaPhase.downloading && ota.progress > 0;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Update firmware',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
              const SizedBox(height: 8),
              Text(
                ota.isSimulated
                    ? 'Mode simulasi: alur update diuji tanpa mengunduh '
                        'firmware, menulis flash, atau me-restart ESP32.'
                    : 'ABOT mengunduh firmware sendiri lewat WiFi. Pastikan '
                        'ABOT sudah tersambung ke WiFi dan baterai cukup.',
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Icon(icon, color: iconColor),
                  const SizedBox(width: 8),
                  Expanded(child: Text(_statusText(ota))),
                ],
              ),
              if (ota.awaitingDeviceConfirm &&
                  ota.deviceConfirmDeadline != null) ...[
                const SizedBox(height: 12),
                _DeviceConfirmBanner(deadline: ota.deviceConfirmDeadline!),
              ],
              if (showProgress) ...[
                const SizedBox(height: 12),
                LinearProgressIndicator(
                  value: determinate ? ota.progress : null,
                ),
              ],
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: _buildAction(context, ota),
              ),
              if (ota.canCancel) ...[
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    onPressed: ota.cancelUpdate,
                    child: const Text('Batalkan'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAction(BuildContext context, OtaService ota) {
    switch (ota.phase) {
      case OtaPhase.available:
        return FilledButton.icon(
          onPressed: () => _confirmAndStart(context, ota),
          icon: const Icon(Icons.system_update_alt_rounded),
          label: Text('Update ke v${ota.manifest?.version ?? '?'}'),
        );

      case OtaPhase.checking:
        return const FilledButton(
          onPressed: null,
          child: Text('Memeriksa...'),
        );

      case OtaPhase.failed:
        return FilledButton.icon(
          onPressed: () => _check(context, ota),
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Coba lagi'),
        );

      case OtaPhase.idle:
      case OtaPhase.upToDate:
      case OtaPhase.success:
        return FilledButton.tonalIcon(
          onPressed: () => _check(context, ota),
          icon: const Icon(Icons.search_rounded),
          label: const Text('Cek pembaruan'),
        );

      default:
        return const FilledButton(
          onPressed: null,
          child: Text('Update berjalan — jangan matikan ABOT'),
        );
    }
  }
}

class _Requirement {
  const _Requirement({
    required this.label,
    required this.ok,
    required this.blocking,
  });

  final String label;
  final bool ok;

  /// true = tombol Update dinonaktifkan bila syarat ini tidak terpenuhi.
  final bool blocking;
}

/// Kotak mencolok "Tekan tombol ACTION di ABOT" dengan hitung mundur 45 dtk.
class _DeviceConfirmBanner extends StatefulWidget {
  const _DeviceConfirmBanner({required this.deadline});

  final DateTime deadline;

  @override
  State<_DeviceConfirmBanner> createState() => _DeviceConfirmBannerState();
}

class _DeviceConfirmBannerState extends State<_DeviceConfirmBanner> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final left = widget.deadline.difference(DateTime.now()).inSeconds;
    final seconds = left < 0 ? 0 : left;
    final total = OtaService.deviceConfirmTimeout.inSeconds;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.orange.withValues(alpha: 0.15),
        border: Border.all(color: Colors.orange, width: 1.5),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          const Icon(Icons.touch_app_rounded, size: 36, color: Colors.orange),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Tekan tombol ACTION di ABOT',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
                const SizedBox(height: 2),
                Text(
                  seconds > 0
                      ? 'Untuk menyetujui update. Sisa waktu $seconds detik.'
                      : 'Waktu habis — ABOT akan membatalkan update.',
                  style: const TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 6),
                LinearProgressIndicator(
                  value: total == 0 ? 0 : seconds / total,
                  color: Colors.orange,
                  backgroundColor: Colors.orange.withValues(alpha: 0.2),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
