import 'package:flutter/material.dart';

import '../services/abot_device_state.dart';
import '../services/gps_service.dart';
import '../theme/app_theme.dart';

/// Satu masalah yang perlu ditangani pengemudi.
class HomeIssue {
  final IconData icon;
  final String title;
  final String? message;
  final Color color;
  final String? actionLabel;
  final VoidCallback? onAction;

  const HomeIssue({
    required this.icon,
    required this.title,
    required this.color,
    this.message,
    this.actionLabel,
    this.onAction,
  });
}

/// Susun daftar masalah beranda, urut dari yang paling penting.
///
/// ABOT "belum terhubung"/"menghubungkan" sengaja tidak ditampilkan di sini
/// karena sudah terlihat di dock dan biasanya hanya sesaat saat app dibuka.
List<HomeIssue> buildHomeIssues({
  required AbotLinkStatus abotStatus,
  required GpsStatus gpsStatus,
  required String gpsError,
  required VoidCallback onAbotHelp,
  required VoidCallback onOpenSettings,
  required VoidCallback onEnableLocation,
  required VoidCallback onRequestPermission,
  required VoidCallback onOpenAppSettings,
  required VoidCallback onRetryGps,
}) {
  final issues = <HomeIssue>[];

  switch (abotStatus) {
    case AbotLinkStatus.offline:
    case AbotLinkStatus.stale:
      issues.add(HomeIssue(
        icon: Icons.power_settings_new,
        title: abotStatus == AbotLinkStatus.offline
            ? 'ABOT belum tersambung'
            : 'ABOT tidak ada kabar',
        message: 'Nyalakan ABOT & pastikan WiFi/hotspot HP aktif',
        color: AppColors.destination,
        actionLabel: 'Cara nyalakan',
        onAction: onAbotHelp,
      ));
      break;
    case AbotLinkStatus.authFailed:
      issues.add(HomeIssue(
        icon: Icons.key_off,
        title: 'Token ditolak ABOT',
        message: 'Samakan token di app dengan token di ABOT',
        color: AppColors.destination,
        actionLabel: 'Buka Pengaturan',
        onAction: onOpenSettings,
      ));
      break;
    case AbotLinkStatus.noToken:
      issues.add(HomeIssue(
        icon: Icons.key,
        title: 'Token ABOT belum diisi',
        message: 'Isi token MQTT agar app bisa menyambung ke ABOT',
        color: AppColors.warning,
        actionLabel: 'Buka Pengaturan',
        onAction: onOpenSettings,
      ));
      break;
    default:
      break;
  }

  switch (gpsStatus) {
    case GpsStatus.serviceDisabled:
      issues.add(HomeIssue(
        icon: Icons.location_off,
        title: 'Lokasi HP mati',
        color: AppColors.warning,
        actionLabel: 'Nyalakan',
        onAction: onEnableLocation,
      ));
      break;
    case GpsStatus.permissionDenied:
      issues.add(HomeIssue(
        icon: Icons.location_disabled,
        title: 'Izin lokasi belum diberikan',
        color: AppColors.warning,
        actionLabel: 'Izinkan',
        onAction: onRequestPermission,
      ));
      break;
    case GpsStatus.permissionDeniedForever:
      issues.add(HomeIssue(
        icon: Icons.location_disabled,
        title: 'Izin lokasi ditolak permanen',
        color: AppColors.destination,
        actionLabel: 'Buka izin',
        onAction: onOpenAppSettings,
      ));
      break;
    case GpsStatus.error:
      issues.add(HomeIssue(
        icon: Icons.gps_off,
        title: gpsError.isEmpty ? 'GPS bermasalah' : 'GPS: $gpsError',
        color: AppColors.destination,
        actionLabel: 'Coba lagi',
        onAction: onRetryGps,
      ));
      break;
    default:
      break;
  }

  return issues;
}

/// Kartu peringatan di atas peta: masalah utama besar, sisanya diringkas.
class HomeStatusAlert extends StatelessWidget {
  final List<HomeIssue> issues;

  const HomeStatusAlert({super.key, required this.issues});

  @override
  Widget build(BuildContext context) {
    if (issues.isEmpty) return const SizedBox.shrink();

    final scheme = Theme.of(context).colorScheme;
    final main = issues.first;
    final others = issues.skip(1).toList();

    return Material(
      color: scheme.surface,
      elevation: 4,
      shadowColor: Colors.black38,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _mainIssue(context, main),
          for (final issue in others) _compactIssue(context, issue),
        ],
      ),
    );
  }

  Widget _mainIssue(BuildContext context, HomeIssue issue) {
    final scheme = Theme.of(context).colorScheme;
    final hasMessage = issue.message != null;

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      child: Row(
        crossAxisAlignment:
            hasMessage ? CrossAxisAlignment.start : CrossAxisAlignment.center,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: issue.color,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(issue.icon, color: Colors.white, size: 21),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  issue.title,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurface,
                  ),
                ),
                if (hasMessage) ...[
                  const SizedBox(height: 2),
                  Text(
                    issue.message!,
                    style: TextStyle(
                      fontSize: 13,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
                if (hasMessage && issue.actionLabel != null) ...[
                  const SizedBox(height: 8),
                  FilledButton.tonal(
                    onPressed: issue.onAction,
                    style: FilledButton.styleFrom(
                      backgroundColor: issue.color.withValues(alpha: 0.14),
                      foregroundColor: issue.color,
                      minimumSize: const Size(0, 38),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(
                      issue.actionLabel!,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (!hasMessage && issue.actionLabel != null)
            TextButton(
              onPressed: issue.onAction,
              style: TextButton.styleFrom(foregroundColor: issue.color),
              child: Text(
                issue.actionLabel!,
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
        ],
      ),
    );
  }

  Widget _compactIssue(BuildContext context, HomeIssue issue) {
    return Container(
      color: issue.color.withValues(alpha: 0.12),
      padding: const EdgeInsets.fromLTRB(14, 2, 4, 2),
      child: Row(
        children: [
          Icon(issue.icon, size: 17, color: issue.color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              issue.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Theme.of(context).colorScheme.onSurface,
              ),
            ),
          ),
          if (issue.actionLabel != null)
            TextButton(
              onPressed: issue.onAction,
              style: TextButton.styleFrom(foregroundColor: issue.color),
              child: Text(
                issue.actionLabel!,
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
        ],
      ),
    );
  }
}

/// Lembar bantuan "Cara menyalakan ABOT".
Future<void> showAbotPowerHelp(
  BuildContext context, {
  required VoidCallback onCheck,
}) {
  const steps = [
    'Geser saklar ON di casing ABOT. Tunggu mata ABOT muncul di layar.',
    'Nyalakan hotspot/WiFi yang sama dengan yang diisi di ABOT.',
    'Bila baterai lemah, colok USB-C pengisi daya dulu beberapa menit.',
    'Tekan "Cek sekarang". ABOT biasanya tersambung dalam 10–20 detik.',
  ];

  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) {
      final scheme = Theme.of(sheetContext).colorScheme;

      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Cara menyalakan ABOT',
                style: Theme.of(sheetContext).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
              ),
              const SizedBox(height: 14),
              for (var i = 0; i < steps.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      CircleAvatar(
                        radius: 13,
                        backgroundColor: scheme.primaryContainer,
                        child: Text(
                          '${i + 1}',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: scheme.onPrimaryContainer,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          steps[i],
                          style: const TextStyle(fontSize: 14.5, height: 1.35),
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 6),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () {
                    Navigator.of(sheetContext).pop();
                    onCheck();
                  },
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                  ),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Cek sekarang'),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
