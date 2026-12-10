import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/abot_device_state.dart';
import '../services/music_controller.dart';
import '../theme/app_theme.dart';
import 'abot_face.dart';

/// Ringkasan status ABOT yang dipakai dock, panel, dan kartu peringatan.
class AbotStatusInfo {
  final String title;
  final Color color;

  /// true bila ABOT bisa diajak bicara sekarang.
  final bool ready;

  /// true bila sedang menyambung (tampilkan indikator berputar).
  final bool busy;

  const AbotStatusInfo({
    required this.title,
    required this.color,
    this.ready = false,
    this.busy = false,
  });

  factory AbotStatusInfo.of(AbotDeviceState device) {
    if (device.connectInProgress) {
      return const AbotStatusInfo(
        title: 'Menghubungkan...',
        color: AppColors.accent,
        busy: true,
      );
    }

    switch (device.status) {
      case AbotLinkStatus.online:
        return const AbotStatusInfo(
          title: 'ABOT siap',
          color: AppColors.success,
          ready: true,
        );
      case AbotLinkStatus.connecting:
        return const AbotStatusInfo(
          title: 'Menghubungkan...',
          color: AppColors.accent,
          busy: true,
        );
      case AbotLinkStatus.stale:
        return const AbotStatusInfo(
          title: 'ABOT tidak ada kabar',
          color: AppColors.warning,
        );
      case AbotLinkStatus.offline:
        return const AbotStatusInfo(
          title: 'ABOT offline',
          color: AppColors.destination,
        );
      case AbotLinkStatus.disconnected:
        return const AbotStatusInfo(
          title: 'ABOT belum terhubung',
          color: Colors.grey,
        );
      case AbotLinkStatus.authFailed:
        return const AbotStatusInfo(
          title: 'Token ditolak ABOT',
          color: AppColors.destination,
        );
      case AbotLinkStatus.noToken:
        return const AbotStatusInfo(
          title: 'Atur token ABOT',
          color: Colors.grey,
        );
    }
  }
}

/// Format nilai perangkat agar sama di semua layar.
class AbotFormat {
  static String clock(DateTime time) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(time.hour)}:${two(time.minute)}';
  }

  static String ago(Duration duration) {
    if (duration.inSeconds < 60) return '${duration.inSeconds} dtk lalu';
    if (duration.inMinutes < 60) return '${duration.inMinutes} mnt lalu';
    return '${duration.inHours} jam lalu';
  }

  static String uptime(int? seconds) {
    if (seconds == null) return '-';
    final d = Duration(seconds: seconds);
    if (d.inDays > 0) return '${d.inDays} h ${d.inHours % 24} j';
    if (d.inHours > 0) return '${d.inHours} j ${d.inMinutes % 60} mnt';
    if (d.inMinutes > 0) return '${d.inMinutes} mnt';
    return '${d.inSeconds} dtk';
  }

  /// Label sinyal WiFi dari RSSI (dBm).
  static ({String label, Color color})? wifi(int? rssi) {
    if (rssi == null || rssi == 0) return null;
    if (rssi >= -60) return (label: 'Kuat', color: AppColors.success);
    if (rssi >= -72) return (label: 'Sedang', color: AppColors.warning);
    return (label: 'Lemah', color: AppColors.destination);
  }

  static Color batteryColor(int percent) {
    if (percent < 20) return AppColors.destination;
    if (percent < 50) return AppColors.warning;
    return AppColors.success;
  }

  /// Persen baterai bila sensor terpasang, selain itu null.
  static int? batteryPercent(AbotDeviceState device) {
    if (!device.batteryKnown || !device.batteryHasSensor) return null;
    return device.batteryPercent;
  }

  static String volume(int? level) {
    if (level == null) return '-';
    if (level == 0) return 'Bisu';
    return '$level/${AbotDeviceState.volumeMax}';
  }
}

/// Wajah ABOT di kotak gelap dengan cincin warna status.
class AbotAvatar extends StatelessWidget {
  final AbotDeviceState device;
  final double size;

  const AbotAvatar({super.key, required this.device, this.size = 48});

  @override
  Widget build(BuildContext context) {
    final info = AbotStatusInfo.of(device);
    final awake = info.ready || info.busy;

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: awake ? const Color(0xFF0B1526) : const Color(0xFF2A3340),
        borderRadius: BorderRadius.circular(size * 0.3),
        border: Border.all(color: info.color, width: 2.5),
      ),
      alignment: Alignment.center,
      child: AbotFace(
        size: size * 0.7,
        color: awake ? const Color(0xFFE8F4FF) : const Color(0xFF8A96A6),
        happy: info.ready,
        blinkInterval: awake ? const Duration(seconds: 4) : Duration.zero,
      ),
    );
  }
}

/// Baris dock ABOT di bawah peta.
///
/// Tap atau geser ke atas untuk membuka panel lengkap. Saat ABOT tidak siap,
/// tombol aksi ([onAction]) menggantikan panah, mis. "Cek" atau "Atur".
class AbotDock extends StatelessWidget {
  final AbotDeviceState device;
  final VoidCallback onOpen;
  final VoidCallback onAction;

  /// true saat tombol "Cek" sedang bekerja.
  final bool checking;

  const AbotDock({
    super.key,
    required this.device,
    required this.onOpen,
    required this.onAction,
    this.checking = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final info = AbotStatusInfo.of(device);

    return Material(
      color: scheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onOpen,
        onLongPress: onOpen,
        child: GestureDetector(
          onVerticalDragEnd: (details) {
            if ((details.primaryVelocity ?? 0) < -150) onOpen();
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
            child: Row(
              children: [
                AbotAvatar(device: device, size: 48),
                const SizedBox(width: 12),
                Expanded(child: _texts(context, info)),
                const SizedBox(width: 8),
                _trailing(context, info),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _texts(BuildContext context, AbotStatusInfo info) {
    final scheme = Theme.of(context).colorScheme;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: Text(
                info.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: scheme.onSurface,
                ),
              ),
            ),
            const SizedBox(width: 6),
            _StatusDot(color: info.color, busy: info.busy),
          ],
        ),
        const SizedBox(height: 3),
        if (info.ready) _onlineFacts(context) else _offlineLine(context),
      ],
    );
  }

  Widget _onlineFacts(BuildContext context) {
    final facts = <Widget>[];
    final battery = AbotFormat.batteryPercent(device);
    final wifi = AbotFormat.wifi(device.wifiRssi);

    if (battery != null) {
      facts.add(_Fact(
        icon: device.batteryCharging ? Icons.battery_charging_full : Icons.battery_std,
        text: '$battery%',
        color: AbotFormat.batteryColor(battery),
      ));
    }
    if (wifi != null) {
      facts.add(_Fact(icon: Icons.wifi, text: wifi.label, color: wifi.color));
    }
    if (device.volumeLevel != null) {
      facts.add(_Fact(
        icon: device.volumeLevel == 0 ? Icons.volume_off : Icons.volume_up,
        text: AbotFormat.volume(device.volumeLevel),
      ));
    }
    // Musik yang sedang diputar di ABOT (dari tab Musik / perintah suara).
    final music = context.watch<MusicController?>();
    if (music != null && music.isActive) {
      final title = music.current?.title ?? music.externalTitle;
      if (title != null && title.isNotEmpty) {
        facts.add(_Fact(
          icon: music.state == AbotMusicState.paused ? Icons.pause : Icons.music_note,
          text: title,
          color: Theme.of(context).colorScheme.primary,
          maxTextWidth: 150,
        ));
      }
    }
    if (facts.isEmpty) {
      return _line(context, 'Menunggu data pertama dari ABOT...');
    }

    return Wrap(spacing: 12, runSpacing: 2, children: facts);
  }

  Widget _offlineLine(BuildContext context) {
    switch (device.status) {
      case AbotLinkStatus.noToken:
        return _line(context, 'Isi token di Pengaturan untuk menyambung');
      case AbotLinkStatus.authFailed:
        return _line(context, 'Periksa token ABOT di Pengaturan');
      case AbotLinkStatus.connecting:
        return _line(context, 'Menunggu jawaban ABOT...');
      default:
        break;
    }

    final parts = <String>[];
    final seen = device.lastSeen;
    if (seen != null) {
      parts.add('Terakhir terlihat ${AbotFormat.clock(seen)}');
    } else {
      parts.add('Nyalakan ABOT lalu tekan Cek');
    }
    final battery = AbotFormat.batteryPercent(device);
    if (battery != null) parts.add('baterai $battery%');

    return _line(context, parts.join(' · '));
  }

  Widget _line(BuildContext context, String text) {
    return Text(
      text,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 13,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
  }

  Widget _trailing(BuildContext context, AbotStatusInfo info) {
    final scheme = Theme.of(context).colorScheme;

    if (info.ready) {
      return Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
          color: scheme.surface,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Icon(Icons.keyboard_arrow_up_rounded, color: scheme.primary),
      );
    }

    final needsSettings = device.status == AbotLinkStatus.noToken || device.status == AbotLinkStatus.authFailed;
    final busy = checking || info.busy;

    return FilledButton.icon(
      onPressed: busy ? null : onAction,
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 46),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      icon: busy
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(needsSettings ? Icons.settings : Icons.refresh, size: 18),
      label: Text(needsSettings ? 'Atur' : 'Cek'),
    );
  }
}

class _StatusDot extends StatelessWidget {
  final Color color;
  final bool busy;

  const _StatusDot({required this.color, this.busy = false});

  @override
  Widget build(BuildContext context) {
    if (busy) {
      return SizedBox(
        width: 10,
        height: 10,
        child: CircularProgressIndicator(strokeWidth: 2, color: color),
      );
    }

    return Container(
      width: 9,
      height: 9,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(color: color.withValues(alpha: 0.35), spreadRadius: 3),
        ],
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  final IconData icon;
  final String text;
  final Color? color;

  /// Batas lebar teks (judul lagu panjang dipotong dengan "...").
  final double? maxTextWidth;

  const _Fact({required this.icon, required this.text, this.color, this.maxTextWidth});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: color ?? scheme.onSurfaceVariant),
        const SizedBox(width: 3),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxTextWidth ?? double.infinity),
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: scheme.onSurface,
            ),
          ),
        ),
      ],
    );
  }
}
