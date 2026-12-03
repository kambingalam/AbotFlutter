import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import '../config/map_tiles.dart';
import '../widgets/battery_optimization_dialog.dart';
import '../widgets/fade_scale_transition.dart';
import '../models/place.dart';
import '../models/trip.dart';
import '../services/haptic_service.dart';
import '../services/abot_device_state.dart';
import '../services/osrm_service.dart';
import '../services/tts_service.dart';
import '../services/trip_manager.dart';
import '../theme/app_theme.dart';
import '../widgets/animated_bottom_sheet.dart';
import '../widgets/abot_dock.dart';
import '../widgets/map_controls.dart';
import '../widgets/trip_route_card.dart';
import 'driving_screen.dart';

class PreviewScreen extends StatefulWidget {
  final Place destination;

  const PreviewScreen({super.key, required this.destination});

  @override
  State<PreviewScreen> createState() => _PreviewScreenState();
}

class _PreviewScreenState extends State<PreviewScreen> {
  final MapController _map = MapController();
  bool _loading = true;
  String? _error;
  List<Trip> _trips = [];
  int _selectedIndex = 0;

  @override
  void initState() {
    super.initState();
    _loadRoutes();
  }

  Future<void> _loadRoutes() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    final manager = context.read<TripManager>();
    final osrm = context.read<OsrmService>();

    // Pastikan GPS ada
    if (manager.lastPosition == null) {
      try {
        await manager.gps.start();
        final pos = await manager.gps.positionStream.first.timeout(
          const Duration(seconds: 10),
        );
        manager.lastPosition = pos;
      } catch (_) {
        await HapticService.warning();
        setState(() {
          _loading = false;
          _error = 'GPS belum dapat posisi. Coba di luar ruangan.';
        });
        return;
      }
    }

    final pos = manager.lastPosition!;

    final trips = await osrm.getRoutes(
      fromLat: pos.latitude,
      fromLon: pos.longitude,
      toLat: widget.destination.lat,
      toLon: widget.destination.lon,
      destinationName:
          widget.destination.shortName ?? widget.destination.displayName,
      alternatives: 3,
    );

    if (!mounted) return;

    if (trips.isEmpty) {
      await HapticService.warning();
      setState(() {
        _loading = false;
        _error = 'Gagal hitung rute. Coba lagi.';
      });
      return;
    }

    setState(() {
      _trips = trips;
      _selectedIndex = 0;
      _loading = false;
    });

    _fitBounds(trips.first);
  }

  void _fitBounds(Trip trip) {
    if (trip.coords.isEmpty) return;

    final points = trip.coords.map((c) => LatLng(c[1], c[0])).toList();
    if (points.isEmpty) return;

    double minLat = points.first.latitude;
    double maxLat = points.first.latitude;
    double minLon = points.first.longitude;
    double maxLon = points.first.longitude;

    for (final p in points) {
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude < minLon) minLon = p.longitude;
      if (p.longitude > maxLon) maxLon = p.longitude;
    }

    final bounds = LatLngBounds(LatLng(minLat, minLon), LatLng(maxLat, maxLon));

    // Delay dikit biar map siap, lalu fit bounds
    Future.delayed(const Duration(milliseconds: 100), () {
      if (!mounted) return;
      try {
        _map.fitCamera(
          CameraFit.bounds(
            bounds: bounds,
            padding: const EdgeInsets.only(
              top: 150, // tombol kembali & label di atas
              bottom: 470, // biar tidak ketutup lembar bawah
              left: 40,
              right: 40,
            ),
          ),
        );
      } catch (e) {
        debugPrint('[MAP] fitCamera error: $e');
      }
    });
  }

  void _selectRoute(int idx) {
    setState(() => _selectedIndex = idx);
    _fitBounds(_trips[idx]);
  }

  Future<void> _start({bool simulate = false}) async {
    if (_trips.isEmpty) return;
    if (!simulate) {
      await BatteryOptimizationDialog.showIfNeeded(context);
      if (!mounted) return;
    }

    final trip = _trips[_selectedIndex];

    final manager = context.read<TripManager>();
    final tts = context.read<TtsService>();

    await HapticService.tap();

    final ok = await manager.startTripWithPlan(trip);
    if (!ok || !mounted) return;

    await manager.startDriving();

    if (!mounted) return;
    await tts.speakTripStart(trip.destinationName);

    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      FadeScalePageRoute(page: DrivingScreen(simulate: simulate)),
    );
  }

  Future<void> _goBack() async {
    await HapticService.tap();
    if (!mounted) return;
    Navigator.pop(context);
  }

  bool get _canStart => !_loading && _error == null && _trips.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final device = context.watch<AbotDeviceState>();
    final destinationName =
        widget.destination.shortName ?? widget.destination.displayName;
    final destinationPoint = LatLng(widget.destination.lat, widget.destination.lon);
    final selectedTrip = _trips.isEmpty ? null : _trips[_selectedIndex];

    return Scaffold(
      body: Stack(
        children: [
          // ---------------- Peta ----------------
          FlutterMap(
            mapController: _map,
            options: MapOptions(
              initialCenter: destinationPoint,
              initialZoom: 13,
              backgroundColor: MapTiles.background(Theme.of(context).brightness),
            ),
            children: [
              MapTiles.layer(context),

              // Rute alternatif (abu-abu, bisa dipilih dari daftar).
              if (_trips.isNotEmpty)
                PolylineLayer(
                  polylines: [
                    for (var i = 0; i < _trips.length; i++)
                      if (i != _selectedIndex)
                        Polyline(
                          points: _routePoints(_trips[i]),
                          strokeWidth: 5,
                          color: scheme.outline.withValues(alpha: 0.75),
                          borderStrokeWidth: 1.5,
                          borderColor: scheme.surface.withValues(alpha: 0.8),
                        ),
                  ],
                ),

              // Rute terpilih (biru tebal berbingkai).
              if (selectedTrip != null)
                PolylineLayer(
                  polylines: [
                    Polyline(
                      points: _routePoints(selectedTrip),
                      strokeWidth: 7,
                      color: const Color(0xFF2E7CF6),
                      borderStrokeWidth: 2.5,
                      borderColor: const Color(0xFF0D47A1),
                    ),
                  ],
                ),

              MarkerLayer(
                markers: [
                  if (selectedTrip != null && selectedTrip.coords.isNotEmpty)
                    Marker(
                      point: LatLng(
                        selectedTrip.coords.first[1],
                        selectedTrip.coords.first[0],
                      ),
                      width: 44,
                      height: 44,
                      child: const UserLocationDot(size: 44),
                    ),
                  Marker(
                    point: destinationPoint,
                    width: 46,
                    height: 46,
                    alignment: Alignment.topCenter,
                    child: const DestinationPin(),
                  ),
                ],
              ),
            ],
          ),

          // ---------------- Atas: kembali ----------------
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
              child: Row(
                children: [
                  MapSquareButton(
                    icon: Icons.arrow_back,
                    tooltip: 'Kembali',
                    onTap: _goBack,
                  ),
                  const SizedBox(width: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    decoration: BoxDecoration(
                      color: scheme.surface,
                      borderRadius: BorderRadius.circular(999),
                      boxShadow: AppShadows.card,
                    ),
                    child: Text(
                      'Pilih rute',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // ---------------- Lembar bawah ----------------
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: AnimatedBottomSheet(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _destinationHeader(context, destinationName),
                  const SizedBox(height: 12),
                  if (_loading)
                    Column(
                      children: List.generate(3, (_) => _RouteCardSkeleton()),
                    )
                  else if (_error != null)
                    _errorBox(context)
                  else
                    ...List.generate(
                      _trips.length,
                      (i) => TripRouteCard(
                        trip: _trips[i],
                        selected: i == _selectedIndex,
                        onTap: () => _selectRoute(i),
                      ),
                    ),
                  const SizedBox(height: 6),
                  _abotRouteStatus(context, device),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _canStart ? () => _start(simulate: false) : null,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(56),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      textStyle: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    icon: const Icon(Icons.navigation_rounded),
                    label: Text(
                      selectedTrip == null
                          ? 'Mulai Trip'
                          : 'Mulai · ${selectedTrip.durationMin.toStringAsFixed(0)} mnt',
                    ),
                  ),
                  const SizedBox(height: 4),
                  TextButton.icon(
                    onPressed: _canStart ? () => _start(simulate: true) : null,
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.orange.shade800,
                    ),
                    icon: const Icon(Icons.play_circle_outline, size: 20),
                    label: const Text('Coba dengan simulasi'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<LatLng> _routePoints(Trip trip) {
    return trip.coords.map((c) => LatLng(c[1], c[0])).toList();
  }

  Widget _destinationHeader(BuildContext context, String name) {
    final scheme = Theme.of(context).colorScheme;
    var address = widget.destination.address ?? widget.destination.displayName;
    if (address.startsWith('$name, ')) {
      address = address.substring(name.length + 2);
    }
    final showAddress = address.isNotEmpty && address != name;

    return Row(
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: AppColors.destination.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(14),
          ),
          child: const Icon(Icons.flag_rounded, color: AppColors.destination),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: scheme.onSurface,
                ),
              ),
              if (showAddress)
                Text(
                  address,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _errorBox(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
      decoration: BoxDecoration(
        color: scheme.errorContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline, color: scheme.onErrorContainer),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _error!,
              style: TextStyle(
                color: scheme.onErrorContainer,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          TextButton(
            onPressed: _loadRoutes,
            child: const Text('Coba lagi'),
          ),
        ],
      ),
    );
  }

  /// Satu baris yang memberi tahu apakah rute akan tampil di ABOT.
  Widget _abotRouteStatus(BuildContext context, AbotDeviceState device) {
    final scheme = Theme.of(context).colorScheme;
    final ready = device.isOnline;

    return Container(
      padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          AbotAvatar(device: device, size: 36),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              ready
                  ? 'Rute akan tampil di layar ABOT'
                  : 'ABOT belum tersambung — navigasi tetap jalan di HP',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: scheme.onSurface,
              ),
            ),
          ),
          Icon(
            ready ? Icons.check_circle : Icons.info_outline,
            size: 20,
            color: ready ? AppColors.success : scheme.onSurfaceVariant,
          ),
        ],
      ),
    );
  }
}

class _RouteCardSkeleton extends StatefulWidget {
  @override
  State<_RouteCardSkeleton> createState() => _RouteCardSkeletonState();
}

class _RouteCardSkeletonState extends State<_RouteCardSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final onSurface = Theme.of(context).colorScheme.onSurface;

    return AnimatedBuilder(
      animation: _controller,
      builder: (_, __) {
        return Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: onSurface.withValues( alpha: 0.1)),
          ),
          child: Row(
            children: [
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: _shimmerGradient(onSurface),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      height: 14,
                      width: 100,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(4),
                        gradient: _shimmerGradient(onSurface),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      height: 10,
                      width: 180,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(4),
                        gradient: _shimmerGradient(onSurface),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  LinearGradient _shimmerGradient(Color onSurface) {
    return LinearGradient(
      colors: [
        onSurface.withValues( alpha: 0.06),
        onSurface.withValues( alpha: 0.14),
        onSurface.withValues( alpha: 0.06),
      ],
      stops: [
        (_controller.value - 0.3).clamp(0.0, 1.0),
        _controller.value,
        (_controller.value + 0.3).clamp(0.0, 1.0),
      ],
    );
  }
}
