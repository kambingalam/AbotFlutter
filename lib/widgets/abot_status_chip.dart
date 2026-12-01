import 'package:flutter/material.dart';

import '../services/abot_device_state.dart';
import '../theme/app_theme.dart';

/// Chip status koneksi ABOT (data asli dari MQTT, bukan mock).
///
/// Contoh tampilan:
///   ● ABOT online · 3 dtk lalu
///   ● ABOT offline · sejak 14:02
///   ● Menghubungkan...
class AbotStatusChip extends StatelessWidget {
  final AbotLinkStatus status;
  final Duration? sinceLastSeen;
  final DateTime? offlineSince;
  final bool busy;
  final VoidCallback? onTap;

  const AbotStatusChip({
    super.key,
    required this.status,
    this.sinceLastSeen,
    this.offlineSince,
    this.busy = false,
    this.onTap,
  });

  static String _ago(Duration d) {
    if (d.inSeconds < 60) return '${d.inSeconds} dtk lalu';
    if (d.inMinutes < 60) return '${d.inMinutes} mnt lalu';
    return '${d.inHours} jam lalu';
  }

  static String _clock(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(t.hour)}:${two(t.minute)}';
  }

  ({Color color, String label}) _describe() {
    switch (status) {
      case AbotLinkStatus.noToken:
        return (color: Colors.grey, label: 'Atur token ABOT');

      case AbotLinkStatus.disconnected:
        return (color: Colors.grey, label: 'ABOT belum terhubung');

      case AbotLinkStatus.connecting:
        return (color: AppColors.accent, label: 'Menghubungkan...');

      case AbotLinkStatus.authFailed:
        return (color: AppColors.destination, label: 'Token ditolak ABOT');

      case AbotLinkStatus.offline:
        final since = offlineSince;
        return (
          color: AppColors.destination,
          label: since == null
              ? 'ABOT offline'
              : 'ABOT offline · sejak ${_clock(since)}',
        );

      case AbotLinkStatus.stale:
        final seen = sinceLastSeen;
        return (
          color: AppColors.warning,
          label: seen == null
              ? 'Tidak ada kabar'
              : 'Tidak ada kabar · ${_ago(seen)}',
        );

      case AbotLinkStatus.online:
        final seen = sinceLastSeen;
        return (
          color: AppColors.success,
          label: seen == null ? 'ABOT online' : 'ABOT online · ${_ago(seen)}',
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final surface = Theme.of(context).colorScheme.surface;
    final onSurface = Theme.of(context).colorScheme.onSurface;
    final info = _describe();
    final tappable = status != AbotLinkStatus.online && !busy;

    return GestureDetector(
      onTap: tappable ? onTap : null,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.circular(AppRadius.pill),
          boxShadow: AppShadows.card,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (busy || status == AbotLinkStatus.connecting)
              SizedBox(
                width: 10,
                height: 10,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: info.color,
                ),
              )
            else
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: info.color,
                  shape: BoxShape.circle,
                ),
              ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                info.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: onSurface,
                ),
              ),
            ),
            if (tappable) ...[
              const SizedBox(width: 4),
              Icon(Icons.refresh, size: 16, color: onSurface),
            ],
          ],
        ),
      ),
    );
  }
}
