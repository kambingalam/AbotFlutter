import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import '../config/app_config.dart';
import '../models/place.dart';
import '../services/abot_conversation_service.dart';
import '../services/abot_device_state.dart';
import '../services/abot_mqtt_service.dart';
import '../services/gps_service.dart';
import '../services/settings_service.dart';
import '../services/tile_cache_service.dart';
import '../services/trip_manager.dart';
import '../theme/app_theme.dart';
import '../widgets/abot_battery_chip.dart';
import '../widgets/abot_condition_card.dart';
import '../widgets/play_link_dialog.dart';
import '../widgets/abot_status_chip.dart';
import '../widgets/onboarding_overlay.dart';
import '../widgets/search_bar_button.dart';
import 'conversation_screen.dart';
import 'preview_screen.dart';
import 'search_screen.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const Duration _pongTimeout = Duration(seconds: 5);

  final MapController _map = MapController();

  bool _followUser = true;
  bool _showOnboarding = false;
  LatLng? _lastFollowed;

  StreamSubscription<Map<String, dynamic>>? _mqttSubscription;
  Timer? _pongTimer;

  // Uji ping dari kartu Kondisi ABOT.
  bool _pinging = false;
  String? _pingResult;
  DateTime? _pingSentAt;

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;

      final settingsService = context.read<SettingsService>();

      if (!settingsService.onboardingDone) {
        setState(() => _showOnboarding = true);
      }

      _listenToMqtt();
    });
  }

  // ============================================================
  // MQTT (hanya untuk ping; data perangkat ada di AbotDeviceState)
  // ============================================================
  void _listenToMqtt() {
    if (_mqttSubscription != null) return;

    final mqtt = context.read<AbotMqttService>();

    _mqttSubscription = mqtt.messages.listen((message) {
      if (!mounted) return;
      if (message['t']?.toString() != 'pong') return;

      final sentAt = _pingSentAt;
      if (sentAt == null) return;

      final rtt = DateTime.now().difference(sentAt).inMilliseconds;

      _pongTimer?.cancel();
      setState(() {
        _pingSentAt = null;
        _pinging = false;
        _pingResult = 'PONG $rtt ms · ${_formatTime(DateTime.now())}';
      });
    });
  }

  Future<void> _pingAbot() async {
    if (_pinging) return;

    final device = context.read<AbotDeviceState>();
    final mqtt = context.read<AbotMqttService>();

    setState(() {
      _pinging = true;
      _pingResult = 'Menyambung ke ABOT...';
    });

    try {
      if (!mqtt.isReady) {
        await device.connect();
      }

      if (!mounted) return;

      if (!mqtt.isReady) {
        throw StateError('ABOT belum terautentikasi');
      }

      _pingSentAt = DateTime.now();
      mqtt.ping();

      setState(() => _pingResult = 'PING terkirim, menunggu PONG...');

      // Hindari status menggantung jika PONG tidak diterima.
      _pongTimer?.cancel();
      _pongTimer = Timer(_pongTimeout, () {
        if (!mounted || _pingSentAt == null) return;

        setState(() {
          _pingSentAt = null;
          _pinging = false;
          _pingResult = 'Tidak ada PONG (timeout ${_pongTimeout.inSeconds} dtk)';
        });
      });
    } catch (error) {
      if (!mounted) return;

      final message = error is StateError ? error.message : '$error';
      setState(() {
        _pingSentAt = null;
        _pinging = false;
        _pingResult = 'Gagal: $message';
      });
    }
  }

  // ============================================================
  // AUDIO (volume & musik lewat AbotDeviceState)
  // ============================================================
  void _sendToAbot(void Function(AbotDeviceState device) action, String? ok) {
    final device = context.read<AbotDeviceState>();

    try {
      action(device);
      if (ok != null) _showSnack(ok);
    } catch (error) {
      final message = error is StateError ? error.message : '$error';
      _showSnack('Gagal kirim ke ABOT: $message');
    }
  }

  void _setVolume(int level) {
    _sendToAbot((device) => device.setVolume(level), null);
  }

  Future<void> _playLink() async {
    final url = await showPlayLinkDialog(context);
    if (!mounted || url == null) return;

    _sendToAbot((device) => device.playUrl(url), 'Perintah putar terkirim');
  }

  void _stopMusic() {
    _sendToAbot((device) => device.stopMusic(), 'Perintah stop terkirim');
  }

  // ============================================================
  // MAP / GPS
  // ============================================================
  LatLng _userLatLng(TripManager manager) {
    final pos = manager.lastPosition;

    if (pos != null) {
      return LatLng(pos.latitude, pos.longitude);
    }

    return const LatLng(
      AppConfig.defaultLat,
      AppConfig.defaultLon,
    );
  }

  void _moveToUser(LatLng userPos) {
    if (!_followUser) return;

    try {
      _map.move(userPos, _map.camera.zoom);
    } catch (_) {
      // Map belum siap; onMapReady akan menanganinya.
    }
  }

  // ============================================================
  // ACTIONS
  // ============================================================
  /// Tap chip status: sambungkan ulang ke ABOT lewat MQTT.
  Future<void> _connectDevice() async {
    final device = context.read<AbotDeviceState>();

    if (device.status == AbotLinkStatus.noToken) {
      _showSnack('Isi token MQTT ABOT di Pengaturan dulu');
      _openSettings();
      return;
    }

    try {
      await device.connect();
      _showSnack('ABOT terhubung');
    } catch (_) {
      _showSnack('Gagal terhubung: ${device.lastError ?? 'tidak diketahui'}');
    }
  }

  void _showSnack(String msg) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _openSearch() async {
    final manager = context.read<TripManager>();

    final result = await Navigator.of(context).push<Place>(
      MaterialPageRoute(
        builder: (_) => SearchScreen(
          currentPosition: manager.lastPosition,
        ),
      ),
    );

    if (result == null || !mounted) return;

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PreviewScreen(destination: result),
      ),
    );
  }

  void _openSettings() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const SettingsScreen(),
      ),
    );
  }

  void _openConversation() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const ConversationScreen(),
      ),
    );
  }

  Future<void> _finishOnboarding() async {
    final settingsService = context.read<SettingsService>();

    await settingsService.setOnboardingDone(true);

    if (!mounted) return;

    setState(() => _showOnboarding = false);
  }

  @override
  void dispose() {
    _pongTimer?.cancel();
    _mqttSubscription?.cancel();
    _map.dispose();

    super.dispose();
  }

  // ============================================================
  // BUILD
  // ============================================================
  @override
  Widget build(BuildContext context) {
    final manager = context.watch<TripManager>();
    final device = context.watch<AbotDeviceState>();
    final unreadChat = context.select<AbotConversationService, int>(
      (chat) => chat.unread,
    );

    final userPos = _userLatLng(manager);
    final surface = Theme.of(context).colorScheme.surface;
    final padding = MediaQuery.of(context).padding;

    // Kamera mengikuti posisi pengguna setiap posisi berubah.
    if (_followUser && _lastFollowed != userPos) {
      _lastFollowed = userPos;

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _moveToUser(userPos);
      });
    }

    return Scaffold(
      body: Stack(
        children: [
          FlutterMap(
            mapController: _map,
            options: MapOptions(
              initialCenter: userPos,
              initialZoom: 15,
              onPositionChanged: (pos, hasGesture) {
                if (hasGesture && _followUser) {
                  setState(() => _followUser = false);
                }
              },
              onMapReady: () {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) _moveToUser(userPos);
                });
              },
            ),
            children: [
              TileLayer(
                urlTemplate:
                    'https://tile-a.openstreetmap.fr/hot/{z}/{x}/{y}.png',
                // TODO: ganti dengan application ID asli sebelum rilis.
                userAgentPackageName: 'com.example.abot_drivers',
                maxZoom: 19,
                tileProvider: TileCacheService.tileProvider,
              ),
              MarkerLayer(
                markers: [
                  Marker(
                    point: userPos,
                    width: 60,
                    height: 60,
                    child: Container(
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.2),
                        shape: BoxShape.circle,
                      ),
                      child: const Center(
                        child: Icon(
                          Icons.my_location,
                          color: AppColors.primary,
                          size: 28,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),

          // ======================================================
          // TOP BAR
          // ======================================================
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: AbotStatusChip(
                            status: device.status,
                            sinceLastSeen: device.sinceLastSeen,
                            offlineSince: device.offlineSince,
                            busy: device.connectInProgress,
                            onTap: _connectDevice,
                          ),
                        ),
                        if (device.batteryKnown) ...[
                          const SizedBox(width: 8),
                          AbotBatteryChip(
                            percent: device.batteryPercent,
                            hasSensor: device.batteryHasSensor,
                            charging: device.batteryCharging,
                            milliVolts: device.batteryMilliVolts,
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Badge(
                    isLabelVisible: unreadChat > 0,
                    label: Text(unreadChat > 9 ? '9+' : '$unreadChat'),
                    child: _circleButton(
                      surface: surface,
                      icon: Icons.forum_outlined,
                      onTap: _openConversation,
                    ),
                  ),
                  const SizedBox(width: 8),
                  _circleButton(
                    surface: surface,
                    icon: Icons.settings,
                    onTap: _openSettings,
                  ),
                ],
              ),
            ),
          ),

          // ======================================================
          // GPS BANNER
          // ======================================================
          if (manager.gpsStatus != GpsStatus.ready)
            Positioned(
              top: 80 + padding.top,
              left: AppSpacing.lg,
              right: AppSpacing.lg,
              child: _gpsBanner(manager),
            ),

          // ======================================================
          // KONDISI ABOT
          // ======================================================
          Positioned(
            left: AppSpacing.lg,
            right: AppSpacing.lg,
            bottom: 150 + padding.bottom,
            child: AbotConditionCard(
              device: device,
              onPing: _pingAbot,
              pinging: _pinging,
              pingResult: _pingResult,
              onVolumeChanged: _setVolume,
              onPlayLink: _playLink,
              onStopMusic: _stopMusic,
            ),
          ),

          // ======================================================
          // RECENTER BUTTON
          // ======================================================
          Positioned(
            right: AppSpacing.lg,
            bottom: 85,
            child: FloatingActionButton.small(
              backgroundColor: surface,
              foregroundColor: AppColors.primary,
              elevation: 2,
              onPressed: () {
                setState(() {
                  _followUser = true;
                  _lastFollowed = userPos;
                });

                try {
                  _map.move(userPos, 15);
                } catch (_) {}
              },
              child: const Icon(Icons.my_location),
            ),
          ),

          // ======================================================
          // SEARCH BAR
          // ======================================================
          Positioned(
            left: AppSpacing.lg,
            right: AppSpacing.lg,
            bottom: AppSpacing.lg + padding.bottom,
            child: SearchBarButton(onTap: _openSearch),
          ),

          // ======================================================
          // ONBOARDING
          // ======================================================
          if (_showOnboarding)
            Positioned.fill(
              child: OnboardingOverlay(
                onFinished: _finishOnboarding,
              ),
            ),
        ],
      ),
    );
  }

  // ============================================================
  // HELPERS
  // ============================================================
  String _formatTime(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');

    return '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }

  Widget _gpsBanner(TripManager manager) {
    final status = manager.gpsStatus;

    String message;
    IconData icon;
    Color color;

    switch (status) {
      case GpsStatus.ready:
        return const SizedBox.shrink();

      case GpsStatus.permissionDenied:
        message = 'Izin lokasi ditolak';
        icon = Icons.location_disabled;
        color = Colors.orange.shade700;
        break;

      case GpsStatus.permissionDeniedForever:
        message = 'Izin lokasi ditolak permanen — buka Pengaturan';
        icon = Icons.location_disabled;
        color = Colors.red.shade700;
        break;

      case GpsStatus.serviceDisabled:
        message = 'Layanan lokasi HP dimatikan';
        icon = Icons.gps_off;
        color = Colors.orange.shade700;
        break;

      case GpsStatus.error:
        final err = manager.gpsError;
        message = err.isEmpty ? 'GPS error' : 'GPS: $err';
        icon = Icons.error_outline;
        color = Colors.red.shade700;
        break;

      case GpsStatus.initializing:
        message = 'Menyalakan GPS...';
        icon = Icons.gps_not_fixed;
        color = Colors.blueGrey;
        break;

      default:
        message = 'Menunggu sinyal GPS...';
        icon = Icons.gps_not_fixed;
        color = Colors.grey.shade700;
    }

    return Material(
      color: Colors.transparent,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 10,
        ),
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(AppRadius.md),
          boxShadow: AppShadows.card,
        ),
        child: Row(
          children: [
            Icon(icon, color: Colors.white, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                message,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _circleButton({
    required Color surface,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: surface,
          shape: BoxShape.circle,
          boxShadow: AppShadows.card,
        ),
        child: Icon(
          icon,
          color: AppColors.primary,
          size: 22,
        ),
      ),
    );
  }
}
