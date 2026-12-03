import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../config/app_config.dart';
import '../services/favorite_places_service.dart';
import '../models/place.dart';
import '../services/history_service.dart';
import '../services/search_service.dart';
import '../services/voice_search_service.dart';
import '../theme/app_theme.dart';
import '../widgets/search_empty_state.dart';
import '../widgets/search_skeleton.dart';
import '../widgets/voice_search_button.dart';

class SearchScreen extends StatefulWidget {
  final Position? currentPosition;

  /// Langsung mulai pencarian suara saat layar dibuka (tombol mic beranda).
  final bool startVoice;

  /// Judul kecil di atas, mis. "Pilih alamat Rumah".
  final String? title;

  const SearchScreen({
    super.key,
    this.currentPosition,
    this.startVoice = false,
    this.title,
  });

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _controller = TextEditingController();
  final _search = SearchService();
  final _history = HistoryService();
  final _voice = VoiceSearchService();

  Timer? _debounce;

  List<Place> _results = [];
  List<Place> _historyList = [];

  bool _loading = false;
  bool _listening = false;
  bool _disposed = false;

  String _lastQuery = '';

  /// Posisi terakhir yang diketahui HP, dipakai bila GPS belum dapat fix.
  Position? _lastKnownPosition;

  Map<FavoriteKind, Place?> _favorites = const {};

  @override
  void initState() {
    super.initState();

    _controller.addListener(_onTextChanged);

    _loadHistory();
    _initVoice();
    _loadLastKnownPosition();
    _loadFavorites();
  }

  Future<void> _loadFavorites() async {
    final favorites = await FavoritePlacesService().getAll();
    if (mounted && !_disposed) setState(() => _favorites = favorites);
  }

  Future<void> _loadLastKnownPosition() async {
    if (widget.currentPosition != null) return;
    try {
      final position = await Geolocator.getLastKnownPosition();
      if (mounted && !_disposed) setState(() => _lastKnownPosition = position);
    } catch (_) {
      // Izin/layanan lokasi mati: SearchService memakai titik tengah Medan.
    }
  }

  // ============================================================
  // VOICE INITIALIZATION
  // ============================================================

  Future<void> _initVoice() async {
    _voice.onListeningChanged = (listening) {
      debugPrint('[SEARCH] listening changed: $listening');

      if (!mounted) return;
      if (_disposed) return;

      if (_listening != listening) {
        setState(() => _listening = listening);
      }
    };

    _voice.onFinalResult = (text) {
      if (!mounted) return;
      if (_disposed) return;

      final recognizedText = text.trim();
      if (recognizedText.isEmpty) return;

      debugPrint('[SEARCH] voice final result: "$recognizedText"');

      // Masukkan hasil suara setelah sesi pengenalan selesai.
      _controller.removeListener(_onTextChanged);

      _controller.value = TextEditingValue(
        text: recognizedText,
        selection: TextSelection.collapsed(offset: recognizedText.length),
      );

      _controller.addListener(_onTextChanged);

      // Paksa pencarian baru meskipun teksnya sama.
      _lastQuery = '';
      _onTextChanged();
    };

    _voice.onError = (message) {
      debugPrint('[SEARCH] voice error: $message');

      if (!mounted) return;
      if (_disposed) return;

      setState(() => _listening = false);

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 3)),
      );
    };

    final available = await _voice.init();

    debugPrint('[SEARCH] voice initialized: $available');

    if (available && widget.startVoice && mounted && !_disposed) {
      await _toggleVoice();
    }
  }

  // ============================================================
  // VOICE BUTTON
  // ============================================================

  Future<void> _toggleVoice() async {
    if (!mounted) return;
    if (_disposed) return;

    debugPrint('[SEARCH] toggle voice: listening=$_listening');

    if (_listening) {
      // Service akan mengatur status listening.
      await _voice.stop();
      return;
    }

    _debounce?.cancel();

    _controller.clear();
    _lastQuery = '';

    setState(() {
      _results = [];
      _loading = false;
    });

    // Tunggu callback onListeningChanged dari service.
    final started = await _voice.start();

    debugPrint('[SEARCH] voice start returned: $started');

    if (!mounted) return;
    if (_disposed) return;

    if (!started) {
      setState(() => _listening = false);
    }
  }

  // ============================================================
  // SEARCH HISTORY
  // ============================================================

  Future<void> _loadHistory() async {
    final history = await _history.getHistory();

    if (!mounted) return;
    if (_disposed) return;

    setState(() {
      _historyList = history;
    });
  }

  // ============================================================
  // TEXT CHANGE & SEARCH
  // ============================================================

  void _onTextChanged() {
    if (!mounted) return;
    if (_disposed) return;

    final query = _controller.text.trim();

    if (query == _lastQuery) return;

    _lastQuery = query;
    _debounce?.cancel();

    if (query.length < 3) {
      setState(() {
        _results = [];
        _loading = false;
      });
      return;
    }

    setState(() {
      _loading = true;
    });

    _debounce = Timer(
      const Duration(milliseconds: 500),
      () => _doSearch(query),
    );
  }

  Future<void> _doSearch(String query) async {
    if (!mounted) return;
    if (_disposed) return;

    try {
      final results = await _search.search(
        query,
        nearLat: (widget.currentPosition ?? _lastKnownPosition)?.latitude,
        nearLon: (widget.currentPosition ?? _lastKnownPosition)?.longitude,
      );

      if (!mounted) return;
      if (_disposed) return;

      // Abaikan hasil lama jika query sudah berubah.
      if (_controller.text.trim() != query) return;

      setState(() {
        _results = results;
        _loading = false;
      });
    } catch (e, stackTrace) {
      debugPrint('[SEARCH] search error: $e');
      debugPrintStack(stackTrace: stackTrace);

      if (!mounted) return;
      if (_disposed) return;

      setState(() {
        _results = [];
        _loading = false;
      });
    }
  }

  // ============================================================
  // SELECT PLACE
  // ============================================================

  Future<void> _selectPlace(Place place) async {
    await _history.add(place);

    // Pemeriksaan mounted harus berdiri sendiri setelah await.
    if (!mounted) return;
    if (_disposed) return;

    Navigator.of(context).pop(place);
  }

  Future<void> _clearHistory() async {
    await _history.clear();
    await _loadHistory();
  }

  /// Ikon menurut nama tempat. Tipe Photon ("house" dsb.) tidak dipakai
  /// karena banyak tempat umum ditandai "house".
  static const List<(List<String>, IconData)> _iconRules = [
    (['masjid', 'mushola', 'musholla', 'surau'], Icons.mosque),
    (['gereja', 'church'], Icons.church),
    (['spbu', 'pertamina', 'shell', 'pom bensin'], Icons.local_gas_station),
    (['rumah sakit', 'rs ', 'klinik', 'puskesmas', 'hospital'], Icons.local_hospital),
    (['apotek', 'apotik', 'kimia farma'], Icons.local_pharmacy),
    (['atm'], Icons.atm),
    (['bank'], Icons.account_balance),
    (['bengkel', 'tambal ban', 'service'], Icons.build),
    (['indomaret', 'alfamart', 'minimarket', 'toko'], Icons.storefront),
    (['mall', 'plaza', 'pasar'], Icons.shopping_bag),
    (['rumah makan', 'restoran', 'resto', 'warung', 'cafe', 'kafe', 'kopi', 'bakso', 'mie'], Icons.restaurant),
    (['hotel', 'penginapan', 'wisma'], Icons.hotel),
    (['sekolah', 'sd ', 'smp', 'sma', 'smk', 'universitas', 'politeknik', 'kampus', 'institut'], Icons.school),
    (['stasiun', 'terminal', 'bandara', 'halte'], Icons.directions_transit),
    (['kantor', 'office'], Icons.work),
    (['taman', 'lapangan', 'park'], Icons.park),
  ];

  IconData _iconFor(Place place) {
    final name = ' ${(place.shortName ?? place.displayName).toLowerCase()} ';

    for (final (keywords, icon) in _iconRules) {
      if (keywords.any(name.contains)) return icon;
    }

    if (name.contains(' jalan ') || name.contains(' jl') || place.type == 'street') {
      return Icons.add_road;
    }
    if (place.type == 'city' || place.type == 'district') {
      return Icons.location_city;
    }
    return Icons.location_on;
  }

  /// Alamat tanpa mengulang nama tempat di depannya.
  String _subtitleFor(Place place) {
    final full = place.address ?? place.displayName;
    final name = place.shortName;
    if (name == null || name.isEmpty) return full;

    final prefix = '$name, ';
    return full.startsWith(prefix) ? full.substring(prefix.length) : full;
  }

  // ============================================================
  // BUILD
  // ============================================================

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final surface = colorScheme.surface;
    final onSurface = colorScheme.onSurface;

    return Scaffold(
      backgroundColor: surface,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Row(
                children: [
                  IconButton(
                    icon: Icon(Icons.arrow_back, color: onSurface),
                    onPressed: () async {
                      if (_listening) {
                        await _voice.cancel();
                      }

                      if (!context.mounted) return;

                      Navigator.pop(context);
                    },
                  ),
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      autofocus: !widget.startVoice,
                      textInputAction: TextInputAction.search,
                      style: TextStyle(color: onSurface, fontSize: 16),
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: colorScheme.surfaceContainerHigh,
                        contentPadding: const EdgeInsets.symmetric(vertical: 16),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(18),
                          borderSide: BorderSide.none,
                        ),
                        hintText: _listening
                            ? 'Mendengarkan...'
                            : (widget.title ?? 'Telusuri di sini'),
                        prefixIcon: Icon(Icons.search, color: colorScheme.primary),
                        suffixIcon: _controller.text.isNotEmpty
                            ? IconButton(
                                icon: Icon(Icons.close, color: onSurface),
                                onPressed: () {
                                  _controller.clear();
                                  _lastQuery = '';

                                  setState(() {
                                    _results = [];
                                    _loading = false;
                                  });
                                },
                              )
                            : VoiceSearchButton(
                                listening: _listening,
                                onTap: _toggleVoice,
                              ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: _loading
                  ? const SearchSkeleton(itemCount: 5)
                  : _results.isNotEmpty
                  ? _buildResults(onSurface)
                  : _controller.text.trim().length >= 3
                  ? SearchEmptyState(
                      onRetry: () => _doSearch(_controller.text.trim()),
                    )
                  : _buildIdle(onSurface),
            ),
          ],
        ),
      ),
    );
  }

  // ============================================================
  // SEARCH RESULTS
  // ============================================================

  Widget _buildResults(Color onSurface) {
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 16),
      itemCount: _results.length,
      itemBuilder: (_, index) {
        final place = _results[index];

        return _StaggeredFadeIn(
          key: ValueKey('${place.displayName}_${place.shortName}'),
          index: index,
          child: _placeTile(place, _iconFor(place), place.distanceLabel),
        );
      },
    );
  }

  // ============================================================
  // SAAT KOLOM CARI KOSONG: kategori sekitar, favorit, riwayat
  // ============================================================

  static const List<({IconData icon, String label, String query})> _categories = [
    (icon: Icons.local_gas_station, label: 'SPBU', query: 'SPBU'),
    (icon: Icons.mosque, label: 'Masjid', query: 'Masjid'),
    (icon: Icons.build, label: 'Bengkel', query: 'Bengkel'),
    (icon: Icons.atm, label: 'ATM', query: 'ATM'),
    (icon: Icons.local_hospital, label: 'Rumah sakit', query: 'Rumah sakit'),
    (icon: Icons.local_pharmacy, label: 'Apotek', query: 'Apotek'),
    (icon: Icons.storefront, label: 'Minimarket', query: 'Indomaret'),
    (icon: Icons.restaurant, label: 'Rumah makan', query: 'Rumah makan'),
  ];

  /// Titik acuan jarak: GPS saat ini, posisi terakhir, atau tengah Medan.
  ({double lat, double lon}) get _origin {
    final position = widget.currentPosition ?? _lastKnownPosition;
    return (
      lat: position?.latitude ?? AppConfig.defaultLat,
      lon: position?.longitude ?? AppConfig.defaultLon,
    );
  }

  String? _distanceFromOrigin(Place place) {
    final origin = _origin;
    return place
        .withDistance(SearchService.distanceKm(origin.lat, origin.lon, place.lat, place.lon))
        .distanceLabel;
  }

  void _searchCategory(String query) {
    _controller.value = TextEditingValue(
      text: query,
      selection: TextSelection.collapsed(offset: query.length),
    );
    FocusScope.of(context).unfocus();
  }

  Widget _buildIdle(Color onSurface) {
    final scheme = Theme.of(context).colorScheme;
    final favorites = <(FavoriteKind, Place)>[
      for (final kind in FavoriteKind.values)
        if (_favorites[kind] case final place?) (kind, place),
    ];

    return ListView(
      padding: const EdgeInsets.only(bottom: 16),
      children: [
        _sectionTitle('Cari di sekitar', onSurface),
        SizedBox(
          height: 44,
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            scrollDirection: Axis.horizontal,
            itemCount: _categories.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, index) {
              final category = _categories[index];
              return ActionChip(
                avatar: Icon(category.icon, size: 18, color: scheme.primary),
                label: Text(category.label),
                labelStyle: const TextStyle(fontWeight: FontWeight.w600),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(999),
                ),
                side: BorderSide(color: scheme.outlineVariant, width: 1.5),
                onPressed: () => _searchCategory(category.query),
              );
            },
          ),
        ),
        if (favorites.isNotEmpty) ...[
          const SizedBox(height: 8),
          _sectionTitle('Tersimpan', onSurface),
          for (final (kind, place) in favorites)
            _placeTile(
              place,
              kind == FavoriteKind.home ? Icons.home : Icons.work,
              _distanceFromOrigin(place),
              title: kind.label,
            ),
        ],
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.sm, 0),
          child: Row(
            children: [
              Text(
                'Terbaru',
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 16,
                  color: onSurface,
                ),
              ),
              const Spacer(),
              if (_historyList.isNotEmpty)
                TextButton(onPressed: _clearHistory, child: const Text('Hapus')),
            ],
          ),
        ),
        if (_historyList.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 8, AppSpacing.lg, 0),
            child: Text(
              'Belum ada riwayat. Ketik nama tempat atau pilih kategori di atas.',
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
          )
        else
          for (final place in _historyList)
            _placeTile(place, Icons.history, _distanceFromOrigin(place)),
      ],
    );
  }

  Widget _sectionTitle(String title, Color onSurface) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 8, AppSpacing.lg, 8),
      child: Text(
        title,
        style: TextStyle(
          fontWeight: FontWeight.w800,
          fontSize: 16,
          color: onSurface,
        ),
      ),
    );
  }

  Widget _placeTile(Place place, IconData icon, String? distance, {String? title}) {
    final scheme = Theme.of(context).colorScheme;

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
      leading: Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Icon(icon, color: scheme.primary),
      ),
      title: Text(
        title ?? place.shortName ?? place.displayName,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontWeight: FontWeight.w700, color: scheme.onSurface),
      ),
      subtitle: Text(
        _subtitleFor(place),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
      ),
      trailing: distance == null
          ? null
          : Text(
              distance,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: scheme.onSurfaceVariant,
              ),
            ),
      onTap: () => _selectPlace(place),
    );
  }

  // ============================================================
  // DISPOSE
  // ============================================================

  @override
  void dispose() {
    _disposed = true;

    _debounce?.cancel();
    _controller.removeListener(_onTextChanged);

    _voice.dispose();
    _controller.dispose();

    super.dispose();
  }
}

// ============================================================
// STAGGERED FADE IN
// ============================================================

class _StaggeredFadeIn extends StatefulWidget {
  final int index;
  final Widget child;

  const _StaggeredFadeIn({super.key, required this.index, required this.child});

  @override
  State<_StaggeredFadeIn> createState() => _StaggeredFadeInState();
}

class _StaggeredFadeInState extends State<_StaggeredFadeIn>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _fade;
  late final Animation<Offset> _slide;

  @override
  void initState() {
    super.initState();

    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 350),
    );

    _fade = CurvedAnimation(parent: _controller, curve: Curves.easeOut);

    _slide = Tween<Offset>(
      begin: const Offset(0, 0.15),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic));

    final delay = (widget.index * 40).clamp(0, 400);

    Future.delayed(Duration(milliseconds: delay), () {
      if (mounted) _controller.forward();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _fade,
      child: SlideTransition(position: _slide, child: widget.child),
    );
  }
}
