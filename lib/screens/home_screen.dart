import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import '../config/app_config.dart';
import '../config/map_tiles.dart';
import '../models/place.dart';
import '../services/abot_check.dart';
import '../services/abot_conversation_service.dart';
import '../services/abot_device_state.dart';
import '../services/abot_mqtt_service.dart';
import '../services/favorite_places_service.dart';
import '../services/gps_service.dart';
import '../services/settings_service.dart';
import '../services/trip_manager.dart';
import '../theme/app_theme.dart';
import '../widgets/abot_dock.dart';
import '../widgets/abot_panel.dart';
import '../widgets/home_status_alert.dart';
import '../widgets/map_controls.dart';
import '../widgets/onboarding_overlay.dart';
import '../widgets/quick_destination_chips.dart';
import 'conversation_screen.dart';
import 'preview_screen.dart';
import 'main_shell.dart';
import 'search_screen.dart';

/// Tab Peta: peta bersih, kartu peringatan berprioritas, dan dock ABOT.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final MapController _map = MapController();
  final FavoritePlacesService _favorites = FavoritePlacesService();

  bool _followUser = true;
  bool _showOnboarding = false;
  LatLng? _lastFollowed;

  /// Dinaikkan setiap kembali dari pencarian agar chip tujuan dimuat ulang.
  int _chipsRefresh = 0;

  bool _checking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadMapStyle();
    // Gaya peta bisa diganti dari tab Pengaturan: ikut perbarui peta.
    MapTiles.preferred.addListener(_onMapStyleChanged);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;

      if (!context.read<SettingsService>().onboardingDone) {
        setState(() => _showOnboarding = true);
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Kembali dari pengaturan lokasi/izin HP: coba nyalakan GPS lagi.
    if (state != AppLifecycleState.resumed || !mounted) return;

    final manager = context.read<TripManager>();
    final status = manager.gpsStatus;
    if (status == GpsStatus.serviceDisabled ||
        status == GpsStatus.permissionDenied ||
        status == GpsStatus.permissionDeniedForever ||
        status == GpsStatus.error) {
      unawaited(manager.initGps());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    MapTiles.preferred.removeListener(_onMapStyleChanged);
    _map.dispose();
    super.dispose();
  }

  // ============================================================
  // GAYA PETA
  // ============================================================
  MapStyle get _mapStyle => MapTiles.preferred.value;

  void _onMapStyleChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadMapStyle() async {
    await MapTiles.load();
    if (mounted) setState(() {});
  }

  Future<void> _toggleMapStyle() async {
    final next = _mapStyle == MapStyle.standard ? MapStyle.humanitarian : MapStyle.standard;
    await MapTiles.setPreferred(next);
    if (!mounted) return;
    setState(() {});
    _showSnack(MapTiles.label(next));
  }

  // ============================================================
  // ABOT
  // ============================================================
  Future<void> _checkAbot() async {
    if (_checking) return;
    setState(() => _checking = true);

    final result = await runAbotCheck(
      device: context.read<AbotDeviceState>(),
      mqtt: context.read<AbotMqttService>(),
    );

    if (!mounted) return;
    setState(() => _checking = false);
    _showSnack(result.message);

    if (result.needsSettings) _openSettings();
  }

  void _onDockAction() {
    final status = context.read<AbotDeviceState>().status;
    if (status == AbotLinkStatus.noToken || status == AbotLinkStatus.authFailed) {
      _openSettings();
    } else {
      _checkAbot();
    }
  }

  Future<void> _openAbotPanel() {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.82,
        minChildSize: 0.4,
        maxChildSize: 0.95,
        builder: (_, controller) => AbotPanel(scrollController: controller),
      ),
    );
  }

  // ============================================================
  // GPS
  // ============================================================
  LatLng _userLatLng(TripManager manager) {
    final pos = manager.lastPosition;
    if (pos != null) return LatLng(pos.latitude, pos.longitude);
    return const LatLng(AppConfig.defaultLat, AppConfig.defaultLon);
  }

  void _moveToUser(LatLng userPos) {
    if (!_followUser) return;
    try {
      _map.move(userPos, _map.camera.zoom);
    } catch (_) {
      // Peta belum siap; onMapReady akan menanganinya.
    }
  }

  void _recenter(LatLng userPos) {
    setState(() {
      _followUser = true;
      _lastFollowed = userPos;
    });
    try {
      _map.move(userPos, 15);
    } catch (_) {}
  }

  // ============================================================
  // NAVIGASI
  // ============================================================
  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
      );
  }

  Future<Place?> _pickPlace({bool voice = false, String? title}) async {
    final manager = context.read<TripManager>();
    final place = await Navigator.of(context).push<Place>(
      MaterialPageRoute(
        builder: (_) => SearchScreen(
          currentPosition: manager.lastPosition,
          startVoice: voice,
          title: title,
        ),
      ),
    );
    if (mounted) setState(() => _chipsRefresh++);
    return place;
  }

  Future<void> _openSearch({bool voice = false}) async {
    final place = await _pickPlace(voice: voice);
    if (place == null || !mounted) return;
    _openPreview(place);
  }

  void _openPreview(Place place) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => PreviewScreen(destination: place)),
    );
  }

  Future<void> _pickFavorite(FavoriteKind kind) async {
    final place = await _pickPlace(title: 'Cari alamat ${kind.label}');
    if (place == null || !mounted) return;

    await _favorites.set(kind, place);
    if (!mounted) return;
    setState(() => _chipsRefresh++);
    _showSnack('${kind.label} disimpan: ${place.shortName ?? place.displayName}');
  }

  void _openSettings() {
    ShellNavigation.go(context, ShellTab.settings);
  }

  void _openConversation() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const ConversationScreen()),
    );
  }

  Future<void> _finishOnboarding() async {
    await context.read<SettingsService>().setOnboardingDone(true);
    if (!mounted) return;
    setState(() => _showOnboarding = false);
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

    if (_followUser && _lastFollowed != userPos) {
      _lastFollowed = userPos;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _moveToUser(userPos);
      });
    }

    final issues = buildHomeIssues(
      abotStatus: device.status,
      gpsStatus: manager.gpsStatus,
      gpsError: manager.gpsError,
      onAbotHelp: () => showAbotPowerHelp(context, onCheck: _checkAbot),
      onOpenSettings: _openSettings,
      onEnableLocation: () => manager.gps.openLocationSettings(),
      onRequestPermission: () => manager.initGps(),
      onOpenAppSettings: () => manager.gps.openAppSettings(),
      onRetryGps: () => manager.initGps(),
    );

    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(child: _mapLayer(context, userPos)),

          // ---------------- Atas: sapaan / peringatan + obrolan ----------
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: issues.isEmpty
                        // Tinggi tetap = tinggi tombol obrolan, supaya sapaan
                        // sejajar di atas (Align tanpa batas tinggi membuat
                        // sapaan turun ke tengah layar).
                        ? SizedBox(
                            height: 50,
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: _greeting(context),
                            ),
                          )
                        : HomeStatusAlert(issues: issues),
                  ),
                  const SizedBox(width: 10),
                  Badge(
                    isLabelVisible: unreadChat > 0,
                    label: Text(unreadChat > 9 ? '9+' : '$unreadChat'),
                    child: _squareButton(
                      context,
                      icon: Icons.forum_outlined,
                      tooltip: 'Obrolan dengan ABOT',
                      onTap: _openConversation,
                    ),
                  ),
                ],
              ),
            ),
          ),

          // ---------------- Bawah: tombol peta + lembar dock --------------
          Align(
            alignment: Alignment.bottomCenter,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 14, 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(child: _attribution(context)),
                      Column(
                        children: [
                          _squareButton(
                            context,
                            icon: _mapStyle == MapStyle.standard ? Icons.layers_outlined : Icons.layers,
                            tooltip: 'Ganti gaya peta',
                            onTap: _toggleMapStyle,
                          ),
                          const SizedBox(height: 10),
                          _squareButton(
                            context,
                            icon: _followUser ? Icons.my_location : Icons.location_searching,
                            tooltip: 'Kembali ke posisi saya',
                            highlight: true,
                            onTap: () => _recenter(userPos),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                _bottomSheet(context, device),
              ],
            ),
          ),

          if (_showOnboarding)
            Positioned.fill(
              child: OnboardingOverlay(onFinished: _finishOnboarding),
            ),
        ],
      ),
    );
  }

  Widget _mapLayer(BuildContext context, LatLng userPos) {
    final brightness = Theme.of(context).brightness;

    return FlutterMap(
      mapController: _map,
      options: MapOptions(
        initialCenter: userPos,
        initialZoom: 15,
        backgroundColor: MapTiles.background(brightness),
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
        MapTiles.layer(context, style: _mapStyle),
        MarkerLayer(
          markers: [
            Marker(
              point: userPos,
              width: 64,
              height: 64,
              child: const UserLocationDot(),
            ),
          ],
        ),
      ],
    );
  }

  Widget _bottomSheet(BuildContext context, AbotDeviceState device) {
    final scheme = Theme.of(context).colorScheme;

    return Container(
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.14),
            blurRadius: 22,
            offset: const Offset(0, -6),
          ),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 5,
              margin: const EdgeInsets.only(bottom: 10),
              decoration: BoxDecoration(
                color: scheme.outlineVariant,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
          AbotDock(
            device: device,
            checking: _checking,
            onOpen: _openAbotPanel,
            onAction: _onDockAction,
          ),
          const SizedBox(height: 12),
          _searchField(context),
          const SizedBox(height: 10),
          QuickDestinationChips(
            refreshToken: _chipsRefresh,
            onSelected: _openPreview,
            onPickFavorite: _pickFavorite,
          ),
        ],
      ),
    );
  }

  Widget _searchField(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Material(
      color: scheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () => _openSearch(),
        child: SizedBox(
          height: 56,
          child: Row(
            children: [
              const SizedBox(width: 16),
              Icon(Icons.search, color: scheme.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Mau ke mana hari ini?',
                  style: TextStyle(
                    fontSize: 16,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(7),
                child: IconButton.filled(
                  tooltip: 'Cari dengan suara',
                  onPressed: () => _openSearch(voice: true),
                  style: IconButton.styleFrom(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: const Icon(Icons.mic),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _greeting(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hour = DateTime.now().hour;
    final String greeting;
    if (hour < 11) {
      greeting = 'Selamat pagi';
    } else if (hour < 15) {
      greeting = 'Selamat siang';
    } else if (hour < 18) {
      greeting = 'Selamat sore';
    } else {
      greeting = 'Selamat malam';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(999),
        boxShadow: AppShadows.card,
      ),
      child: Text(
        greeting,
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w700,
          color: scheme.onSurface,
        ),
      ),
    );
  }

  Widget _attribution(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Align(
      alignment: Alignment.bottomLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: scheme.surface.withValues(alpha: 0.75),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          MapTiles.attribution(_mapStyle),
          style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant),
        ),
      ),
    );
  }

  Widget _squareButton(
    BuildContext context, {
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
    bool highlight = false,
  }) {
    return MapSquareButton(
      icon: icon,
      tooltip: tooltip,
      onTap: onTap,
      accent: highlight,
    );
  }
}
