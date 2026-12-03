import 'package:flutter/material.dart';

import '../models/place.dart';
import '../services/history_service.dart';
import 'device_log_screen.dart';
import 'preview_screen.dart';

/// Tab Riwayat: tujuan terakhir dan akses ke log perangkat.
///
/// Statistik trip harian menyusul (tahap berikutnya).
class HistoryTabScreen extends StatefulWidget {
  /// Naikkan nilai ini agar daftar dimuat ulang.
  final int refreshToken;

  const HistoryTabScreen({super.key, required this.refreshToken});

  @override
  State<HistoryTabScreen> createState() => _HistoryTabScreenState();
}

class _HistoryTabScreenState extends State<HistoryTabScreen> {
  final HistoryService _history = HistoryService();

  List<Place>? _places;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant HistoryTabScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshToken != widget.refreshToken) _load();
  }

  Future<void> _load() async {
    final places = await _history.getHistory();
    if (mounted) setState(() => _places = places);
  }

  Future<void> _clear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Hapus riwayat tujuan?'),
        content: const Text('Daftar tujuan terakhir akan dikosongkan.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    await _history.clear();
    await _load();
  }

  void _open(Place place) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => PreviewScreen(destination: place)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final places = _places;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Riwayat'),
        actions: [
          if (places != null && places.isNotEmpty)
            IconButton(
              tooltip: 'Hapus riwayat',
              onPressed: _clear,
              icon: const Icon(Icons.delete_outline),
            ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: [
            Card(
              margin: EdgeInsets.zero,
              elevation: 0,
              color: scheme.surfaceContainerHigh,
              child: ListTile(
                leading: const Icon(Icons.receipt_long_outlined),
                title: const Text('Log perangkat ABOT'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const DeviceLogScreen()),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Text(
              'Tujuan terakhir',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            if (places == null)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (places.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 40),
                child: Column(
                  children: [
                    Icon(Icons.history, size: 48, color: scheme.outline),
                    const SizedBox(height: 10),
                    Text(
                      'Belum ada tujuan.\nCari tujuan dari tab Peta.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              )
            else
              Card(
                margin: EdgeInsets.zero,
                elevation: 0,
                color: scheme.surfaceContainerHigh,
                child: Column(
                  children: [
                    for (final place in places)
                      ListTile(
                        leading: const Icon(Icons.place_outlined),
                        title: Text(
                          place.shortName?.isNotEmpty == true
                              ? place.shortName!
                              : place.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          place.address ?? place.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: const Icon(Icons.navigation_outlined),
                        onTap: () => _open(place),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
