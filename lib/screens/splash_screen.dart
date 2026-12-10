import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';

import '../services/settings_service.dart';
import '../services/trip_manager.dart';
import '../services/update_service.dart';
import '../theme/app_theme.dart';
import '../widgets/abot_face.dart';
import 'abot_onboarding_screen.dart';
import 'main_shell.dart';

enum _GpsState { loading, ready, failed }

/// Ukuran wajah ABOT saat frame pertama. Harus sama dengan wajah pada
/// splash sistem Android (res/drawable/splash_icon.xml, 150 dp) supaya
/// perpindahan dari splash Android ke splash Flutter tidak terlihat.
const double _faceSize = 150;

/// Jarak wajah naik ke atas setelah muncul.
const double _faceLift = 70;

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with TickerProviderStateMixin {
  late final AnimationController _introController;
  late final AnimationController _routeController;

  late final Animation<double> _backgroundFade;
  late final Animation<double> _faceMove;
  late final Animation<double> _contentFade;
  late final Animation<Offset> _contentSlide;

  _GpsState _gpsState = _GpsState.loading;
  String _version = '';

  @override
  void initState() {
    super.initState();

    _introController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1300),
    );

    _routeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    )..repeat();

    _backgroundFade = CurvedAnimation(
      parent: _introController,
      curve: const Interval(0.0, 0.5, curve: Curves.easeOut),
    );

    _faceMove = CurvedAnimation(
      parent: _introController,
      curve: const Interval(0.3, 0.8, curve: Curves.easeOutCubic),
    );

    _contentFade = CurvedAnimation(
      parent: _introController,
      curve: const Interval(0.55, 1.0, curve: Curves.easeOut),
    );

    _contentSlide = Tween<Offset>(
      begin: const Offset(0, 0.25),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(
        parent: _introController,
        curve: const Interval(0.55, 1.0, curve: Curves.easeOutCubic),
      ),
    );

    _loadVersion();
    _boot();
  }

  Future<void> _loadVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (!mounted) return;
      setState(() => _version = 'v${info.version}');
    } catch (_) {
      // Versi hanya hiasan; abaikan bila gagal dibaca.
    }
  }

  Future<void> _boot() async {
    final manager = context.read<TripManager>();
    final startedAt = DateTime.now();

    unawaited(_initializeGps(manager));

    // Cek update jalan paralel dan tidak menahan splash lebih dari 2 detik.
    final updateFuture = UpdateService.check().timeout(
      const Duration(seconds: 2),
    );

    await _introController.forward();

    const minDisplayMs = 1700;
    final elapsed = DateTime.now().difference(startedAt).inMilliseconds;
    final remaining = minDisplayMs - elapsed;

    if (remaining > 0) {
      await Future.delayed(Duration(milliseconds: remaining));
    }

    if (!mounted) return;

    UpdateService? update;
    try {
      update = await updateFuture;
    } catch (_) {
      update = null;
    }

    if (mounted &&
        update != null &&
        update.updateAvailable &&
        update.htmlUrl != null) {
      await _showUpdateDialog(update);
    }

    if (!mounted) return;

    // Pertama kali / setelah "Lupakan ABOT": buka onboarding pairing ABOT.
    final needsOnboarding = context.read<SettingsService>().needsAbotOnboarding;

    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 450),
        pageBuilder: (_, __, ___) =>
            needsOnboarding ? const AbotOnboardingScreen() : const MainShell(),
        transitionsBuilder: (_, animation, __, child) {
          return FadeTransition(opacity: animation, child: child);
        },
      ),
    );
  }

  Future<void> _initializeGps(TripManager manager) async {
    try {
      final ok = await manager.initGps();
      if (!mounted) return;
      setState(() => _gpsState = ok ? _GpsState.ready : _GpsState.failed);
    } catch (_) {
      if (!mounted) return;
      setState(() => _gpsState = _GpsState.failed);
    }
  }

  Future<void> _showUpdateDialog(UpdateService update) async {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Update tersedia'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Versi baru: ${update.latestTag}'),
            const SizedBox(height: 8),
            const Text(
              'Unduh APK dari GitHub dan install manual. '
              'App akan tetap berfungsi kalau kamu lewati.',
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Nanti'),
          ),
          TextButton(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              // Buka browser ke halaman release GitHub.
              // (paket url_launcher belum ditambahkan — user buka manual via browser)
            },
            child: const Text('Buka GitHub'),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _introController.dispose();
    _routeController.dispose();
    super.dispose();
  }

  String get _statusText {
    switch (_gpsState) {
      case _GpsState.loading:
        return 'Menyiapkan GPS...';
      case _GpsState.ready:
        return 'GPS siap';
      case _GpsState.failed:
        return 'GPS belum aktif';
    }
  }

  Color get _statusColor {
    switch (_gpsState) {
      case _GpsState.loading:
        return Colors.white70;
      case _GpsState.ready:
        return const Color(0xFF69F0AE);
      case _GpsState.failed:
        return const Color(0xFFFFD180);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: AppColors.splash,
      ),
      child: Scaffold(
        backgroundColor: AppColors.splash,
        body: Stack(
          fit: StackFit.expand,
          children: [
            // Gradasi dan lingkaran hiasan muncul pelan setelah frame pertama.
            FadeTransition(
              opacity: _backgroundFade,
              child: const _SplashBackground(),
            ),

            // Wajah ABOT: mulai tepat di tengah (sama dengan splash Android),
            // berkedip, lalu naik memberi ruang untuk nama aplikasi.
            Center(
              child: AnimatedBuilder(
                animation: _faceMove,
                builder: (context, child) {
                  return Transform.translate(
                    offset: Offset(0, -_faceLift * _faceMove.value),
                    child: child,
                  );
                },
                child: const AbotFace(
                  size: _faceSize,
                  color: Colors.white,
                  blinkInterval: Duration(milliseconds: 700),
                ),
              ),
            ),

            // Nama, slogan, dan status GPS.
            Center(
              child: Transform.translate(
                offset: const Offset(0, 62),
                child: SlideTransition(
                  position: _contentSlide,
                  child: FadeTransition(
                    opacity: _contentFade,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'ABOT Driver',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 32,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.8,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Teman perjalanan pintar untuk driver',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.78),
                            fontSize: 14,
                          ),
                        ),
                        const SizedBox(height: 22),
                        _StatusPill(
                          text: _statusText,
                          dotColor: _statusColor,
                          loading: _gpsState == _GpsState.loading,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            // Garis rute bergerak dan versi aplikasi di bagian bawah.
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: SafeArea(
                top: false,
                child: FadeTransition(
                  opacity: _contentFade,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 220,
                          height: 44,
                          child: AnimatedBuilder(
                            animation: _routeController,
                            builder: (context, child) {
                              return CustomPaint(
                                painter: _RoutePainter(
                                  progress: _routeController.value,
                                  accent: Colors.white,
                                  muted: Colors.white,
                                ),
                              );
                            },
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          _version.isEmpty ? ' ' : 'ABOT Driver $_version',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.55),
                            fontSize: 12,
                            letterSpacing: 0.3,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Latar biru bergradasi dengan dua lingkaran transparan sebagai hiasan.
class _SplashBackground extends StatelessWidget {
  const _SplashBackground();

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color(0xFF1E88E5),
                AppColors.splash,
                AppColors.primaryDark,
              ],
            ),
          ),
        ),
        Positioned(
          top: -90,
          right: -70,
          child: _GlowCircle(size: 260),
        ),
        Positioned(
          bottom: -120,
          left: -90,
          child: _GlowCircle(size: 320),
        ),
      ],
    );
  }
}

class _GlowCircle extends StatelessWidget {
  final double size;

  const _GlowCircle({required this.size});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white.withValues(alpha: 0.06),
      ),
    );
  }
}

/// Label status GPS berbentuk kapsul transparan.
class _StatusPill extends StatelessWidget {
  final String text;
  final Color dotColor;
  final bool loading;

  const _StatusPill({
    required this.text,
    required this.dotColor,
    required this.loading,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(AppRadius.pill),
        border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (loading)
            const SizedBox(
              width: 10,
              height: 10,
              child: CircularProgressIndicator(
                strokeWidth: 1.6,
                color: Colors.white,
              ),
            )
          else
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
              ),
            ),
          const SizedBox(width: 8),
          Text(
            text,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

class _RoutePainter extends CustomPainter {
  final double progress;
  final Color accent;
  final Color muted;

  const _RoutePainter({
    required this.progress,
    required this.accent,
    required this.muted,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final centerY = size.height / 2;

    final path = Path()
      ..moveTo(12, centerY)
      ..cubicTo(
        size.width * 0.22,
        centerY,
        size.width * 0.24,
        centerY - 18,
        size.width * 0.43,
        centerY - 9,
      )
      ..cubicTo(
        size.width * 0.60,
        centerY,
        size.width * 0.62,
        centerY + 17,
        size.width * 0.80,
        centerY + 7,
      )
      ..quadraticBezierTo(
        size.width * 0.90,
        centerY + 2,
        size.width - 12,
        centerY,
      );

    final basePaint = Paint()
      ..color = muted.withValues(alpha: 0.28)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;

    canvas.drawPath(path, basePaint);

    final metrics = path.computeMetrics().toList();

    if (metrics.isNotEmpty) {
      final metric = metrics.first;
      final segmentLength = metric.length * 0.22;
      final start = (metric.length * progress) % metric.length;
      final end = start + segmentLength;

      final activePaint = Paint()
        ..color = accent.withValues(alpha: 0.9)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round;

      if (end <= metric.length) {
        canvas.drawPath(metric.extractPath(start, end), activePaint);
      } else {
        canvas.drawPath(metric.extractPath(start, metric.length), activePaint);
        canvas.drawPath(
          metric.extractPath(0, end - metric.length),
          activePaint,
        );
      }

      final point = metric.getTangentForOffset(metric.length * progress);

      if (point != null) {
        final pointPaint = Paint()
          ..color = accent
          ..style = PaintingStyle.fill;

        canvas.drawCircle(point.position, 3, pointPaint);
      }
    }

    final endpointPaint = Paint()
      ..color = accent.withValues(alpha: 0.7)
      ..style = PaintingStyle.fill;

    canvas.drawCircle(Offset(12, centerY), 3, endpointPaint);
    canvas.drawCircle(Offset(size.width - 12, centerY), 3, endpointPaint);
  }

  @override
  bool shouldRepaint(covariant _RoutePainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.accent != accent ||
        oldDelegate.muted != muted;
  }
}
