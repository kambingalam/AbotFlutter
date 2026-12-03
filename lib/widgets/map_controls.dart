import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Tombol kotak membulat di atas peta (sama di beranda, pratinjau, navigasi).
class MapSquareButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  /// Ikon berwarna utama (mis. tombol kembali ke posisi).
  final bool accent;

  /// Tombol sedang aktif (latar warna utama, ikon putih).
  final bool active;

  final double size;

  const MapSquareButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.accent = false,
    this.active = false,
    this.size = 50,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final background = active ? scheme.primary : scheme.surface;
    final foreground = active
        ? scheme.onPrimary
        : (accent ? scheme.primary : scheme.onSurface);

    return Tooltip(
      message: tooltip,
      child: Material(
        color: background,
        elevation: 3,
        shadowColor: Colors.black38,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: SizedBox(
            width: size,
            height: size,
            child: Icon(icon, color: foreground),
          ),
        ),
      ),
    );
  }
}

/// Titik biru posisi pengguna dengan lingkaran halo.
class UserLocationDot extends StatelessWidget {
  final double size;

  const UserLocationDot({super.key, this.size = 60});

  static const Color color = Color(0xFF1E88E5);

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.16),
          shape: BoxShape.circle,
        ),
        alignment: Alignment.center,
        child: Container(
          width: size / 3,
          height: size / 3,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 3.5),
            boxShadow: AppShadows.card,
          ),
        ),
      ),
    );
  }
}

/// Pin tujuan: lingkaran merah berbingkai putih dengan ikon bendera.
///
/// Pakai sebagai child [Marker] berukuran [size] x [size] dengan
/// `alignment: Alignment.topCenter` agar ujung pin tepat di titik tujuan.
class DestinationPin extends StatelessWidget {
  final double size;

  const DestinationPin({super.key, this.size = 46});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: size * 0.72,
            height: size * 0.72,
            decoration: BoxDecoration(
              color: AppColors.destination,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 3),
              boxShadow: AppShadows.card,
            ),
            child: Icon(Icons.flag_rounded, color: Colors.white, size: size * 0.38),
          ),
          Container(
            width: 3,
            height: size * 0.28,
            color: AppColors.destination,
          ),
        ],
      ),
    );
  }
}
