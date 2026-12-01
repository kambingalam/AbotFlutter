import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Chip baterai ABOT untuk beranda.
///
/// Data dari heartbeat / status firmware (>= 3.53.2):
///   batt (persen), bmv (mV), bsrc ("adc" = sensor PCB, "none" = tanpa sensor),
///   chg (1 = mengisi / daya luar).
/// Tanpa sensor (prototipe powerbank) firmware selalu mengirim 100 %, jadi
/// chip menampilkan "Tanpa sensor" alih-alih angka yang menyesatkan.
class AbotBatteryChip extends StatelessWidget {
  final int? percent;
  final bool hasSensor;
  final bool charging;
  final int? milliVolts;

  const AbotBatteryChip({
    super.key,
    required this.percent,
    required this.hasSensor,
    this.charging = false,
    this.milliVolts,
  });

  static const int lowPercent = 20;
  static const int mediumPercent = 50;

  Color _levelColor(int value) {
    if (value < lowPercent) return AppColors.destination;
    if (value < mediumPercent) return AppColors.warning;
    return AppColors.success;
  }

  IconData _levelIcon(int value) {
    if (charging) return Icons.battery_charging_full;
    if (value < lowPercent) return Icons.battery_alert;
    if (value < 35) return Icons.battery_2_bar;
    if (value < 60) return Icons.battery_4_bar;
    if (value < 85) return Icons.battery_5_bar;
    return Icons.battery_full;
  }

  @override
  Widget build(BuildContext context) {
    final surface = Theme.of(context).colorScheme.surface;
    final onSurface = Theme.of(context).colorScheme.onSurface;

    final value = percent;
    final bool showLevel = hasSensor && value != null;

    final IconData icon;
    final Color color;
    final String label;

    if (hasSensor && value != null) {
      final int clamped = value < 0 ? 0 : (value > 100 ? 100 : value);
      icon = _levelIcon(clamped);
      color = _levelColor(clamped);
      label = '$clamped%';
    } else {
      icon = Icons.power;
      color = Colors.grey;
      label = 'Tanpa sensor';
    }

    final tooltip = showLevel && milliVolts != null
        ? 'Baterai ABOT ${(milliVolts! / 1000).toStringAsFixed(2)} V'
        : 'Sensor baterai tidak terpasang (daya luar)';

    return Tooltip(
      message: tooltip,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.circular(AppRadius.pill),
          boxShadow: AppShadows.card,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: showLevel ? color : onSurface,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
