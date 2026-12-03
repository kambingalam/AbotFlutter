import 'package:flutter/material.dart';

import '../models/place.dart';
import '../services/favorite_places_service.dart';
import '../services/history_service.dart';

/// Chip tujuan cepat di beranda: Rumah, Kantor, lalu tujuan terakhir.
///
/// Chip Rumah/Kantor yang belum diatur akan meminta [onPickFavorite].
/// Tekan lama chip Rumah/Kantor untuk mengganti atau menghapus.
class QuickDestinationChips extends StatefulWidget {
  /// Naikkan nilai ini agar daftar dimuat ulang (mis. setelah mencari).
  final int refreshToken;

  final ValueChanged<Place> onSelected;
  final Future<void> Function(FavoriteKind kind) onPickFavorite;

  const QuickDestinationChips({
    super.key,
    required this.refreshToken,
    required this.onSelected,
    required this.onPickFavorite,
  });

  @override
  State<QuickDestinationChips> createState() => _QuickDestinationChipsState();
}

class _QuickDestinationChipsState extends State<QuickDestinationChips> {
  static const int _maxRecent = 3;

  final FavoritePlacesService _favorites = FavoritePlacesService();
  final HistoryService _history = HistoryService();

  Map<FavoriteKind, Place?> _favoritePlaces = const {};
  List<Place> _recent = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant QuickDestinationChips oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshToken != widget.refreshToken) _load();
  }

  Future<void> _load() async {
    final favorites = await _favorites.getAll();
    final history = await _history.getHistory();
    if (!mounted) return;

    bool isFavorite(Place place) => favorites.values.any(
          (fav) =>
              fav != null &&
              (fav.lat - place.lat).abs() < 0.0001 &&
              (fav.lon - place.lon).abs() < 0.0001,
        );

    setState(() {
      _favoritePlaces = favorites;
      _recent = history.where((p) => !isFavorite(p)).take(_maxRecent).toList();
    });
  }

  Future<void> _editFavorite(FavoriteKind kind) async {
    final place = _favoritePlaces[kind];
    if (place == null) {
      await widget.onPickFavorite(kind);
      return;
    }

    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(kind.label),
              subtitle: Text(
                place.displayName,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            ListTile(
              leading: const Icon(Icons.edit_location_alt_outlined),
              title: Text('Ganti alamat ${kind.label}'),
              onTap: () => Navigator.of(sheetContext).pop('change'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: Text('Hapus ${kind.label}'),
              onTap: () => Navigator.of(sheetContext).pop('clear'),
            ),
          ],
        ),
      ),
    );

    if (!mounted || choice == null) return;
    if (choice == 'change') {
      await widget.onPickFavorite(kind);
    } else if (choice == 'clear') {
      await _favorites.clear(kind);
      await _load();
    }
  }

  IconData _favoriteIcon(FavoriteKind kind) {
    switch (kind) {
      case FavoriteKind.home:
        return Icons.home_outlined;
      case FavoriteKind.work:
        return Icons.work_outline;
    }
  }

  @override
  Widget build(BuildContext context) {
    final chips = <Widget>[
      for (final kind in FavoriteKind.values)
        _chip(
          icon: _favoriteIcon(kind),
          label: kind.label,
          unset: _favoritePlaces[kind] == null,
          onTap: () {
            final place = _favoritePlaces[kind];
            if (place == null) {
              widget.onPickFavorite(kind);
            } else {
              widget.onSelected(place);
            }
          },
          onLongPress: () => _editFavorite(kind),
        ),
      for (final place in _recent)
        _chip(
          icon: Icons.history,
          label: place.shortName?.isNotEmpty == true
              ? place.shortName!
              : place.displayName,
          onTap: () => widget.onSelected(place),
        ),
    ];

    return SizedBox(
      height: 44,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: chips.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, index) => chips[index],
      ),
    );
  }

  Widget _chip({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    VoidCallback? onLongPress,
    bool unset = false,
  }) {
    final scheme = Theme.of(context).colorScheme;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          constraints: const BoxConstraints(maxWidth: 180),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: scheme.outlineVariant, width: 1.5),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                unset ? Icons.add : icon,
                size: 18,
                color: unset ? scheme.primary : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  unset ? 'Atur $label' : label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: unset ? scheme.primary : scheme.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
