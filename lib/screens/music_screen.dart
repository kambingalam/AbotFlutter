import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/music_item.dart';
import '../services/abot_device_state.dart';
import '../services/music_controller.dart';

/// Pilih lagu atau radio di HP, suaranya keluar dari speaker ABOT.
class MusicScreen extends StatelessWidget {
  const MusicScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Musik ke ABOT'),
          bottom: const TabBar(
            tabs: [
              Tab(icon: Icon(Icons.radio), text: 'Radio Indonesia'),
              Tab(icon: Icon(Icons.library_music_outlined), text: 'Lagu Audius'),
            ],
          ),
        ),
        body: const Column(
          children: [
            _OfflineBanner(),
            Expanded(
              child: TabBarView(
                children: [
                  _CatalogTab(kind: MusicSource.radio),
                  _CatalogTab(kind: MusicSource.audius),
                ],
              ),
            ),
            _NowPlayingBar(),
          ],
        ),
      ),
    );
  }
}

class _OfflineBanner extends StatelessWidget {
  const _OfflineBanner();

  @override
  Widget build(BuildContext context) {
    final online = context.select<AbotDeviceState, bool>((s) => s.isOnline);
    if (online) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      color: scheme.errorContainer,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Text(
        'ABOT belum terhubung. Lagu bisa dipilih, tapi baru diputar setelah ABOT online.',
        style: TextStyle(color: scheme.onErrorContainer, fontSize: 13),
      ),
    );
  }
}

/// Satu tab katalog: kolom cari + daftar hasil.
class _CatalogTab extends StatefulWidget {
  const _CatalogTab({required this.kind});

  final MusicSource kind;

  @override
  State<_CatalogTab> createState() => _CatalogTabState();
}

class _CatalogTabState extends State<_CatalogTab>
    with AutomaticKeepAliveClientMixin {
  final TextEditingController _queryController = TextEditingController();
  List<MusicItem> _items = const [];
  bool _loading = false;
  String? _error;
  int _requestId = 0;

  bool get _isRadio => widget.kind == MusicSource.radio;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    unawaited(_load(''));
  }

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  Future<void> _load(String query) async {
    final requestId = ++_requestId;
    setState(() {
      _loading = true;
      _error = null;
    });
    final catalog = context.read<MusicController>().catalog;
    try {
      final items = _isRadio
          ? await catalog.radioStations(query: query)
          : await catalog.searchSongs(query);
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _items = items;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _items = const [];
        _loading = false;
        _error = 'Gagal memuat ${_isRadio ? 'daftar radio' : 'lagu'}. Periksa internet HP.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final scheme = Theme.of(context).colorScheme;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: TextField(
            controller: _queryController,
            textInputAction: TextInputAction.search,
            onSubmitted: _load,
            decoration: InputDecoration(
              hintText: _isRadio
                  ? 'Cari stasiun (mis. Prambors, RRI, Medan)'
                  : 'Cari judul atau artis',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: IconButton(
                tooltip: 'Hapus',
                icon: const Icon(Icons.close),
                onPressed: () {
                  _queryController.clear();
                  _load('');
                },
              ),
              filled: true,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(28),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
          child: Text(
            _isRadio
                ? 'Radio internet Indonesia, diurutkan dari yang paling sering didengar.'
                : 'Musik independen dari Audius. Lagu artis populer ada di tab Radio.',
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
        ),
        Expanded(child: _buildList(scheme)),
      ],
    );
  }

  Widget _buildList(ColorScheme scheme) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return _Message(
        icon: Icons.wifi_off,
        text: _error!,
        actionLabel: 'Coba lagi',
        onAction: () => _load(_queryController.text),
      );
    }
    if (_items.isEmpty) {
      return _Message(
        icon: Icons.search_off,
        text: _isRadio
            ? 'Stasiun tidak ditemukan.'
            : 'Lagu tidak ditemukan di Audius. Coba kata kunci lain atau pilih radio.',
      );
    }

    final controller = context.watch<MusicController>();
    return ListView.separated(
      padding: const EdgeInsets.only(bottom: 12),
      itemCount: _items.length,
      separatorBuilder: (_, __) => const Divider(height: 1, indent: 72),
      itemBuilder: (context, index) {
        final item = _items[index];
        final selected = controller.current?.id == item.id;
        final subtitle = [
          item.artist,
          if (item.detail != null) item.detail!,
          if (item.durationLabel.isNotEmpty) item.durationLabel,
        ].where((part) => part.isNotEmpty).join(' · ');

        return ListTile(
          selected: selected,
          leading: _Artwork(item: item),
          title: Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: Icon(
            selected && controller.state == AbotMusicState.playing
                ? Icons.graphic_eq
                : Icons.play_circle_outline,
            color: selected ? scheme.primary : scheme.onSurfaceVariant,
          ),
          onTap: () => controller.playQueue(_items, index),
        );
      },
    );
  }
}

class _Artwork extends StatelessWidget {
  const _Artwork({required this.item});

  final MusicItem item;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fallback = Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: scheme.primaryContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(
        item.live ? Icons.radio : Icons.music_note,
        color: scheme.onPrimaryContainer,
      ),
    );
    final url = item.artworkUrl;
    if (url == null || url.isEmpty) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Image.network(
        url,
        width: 44,
        height: 44,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => fallback,
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({
    required this.icon,
    required this.text,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String text;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: scheme.onSurfaceVariant),
            const SizedBox(height: 12),
            Text(text, textAlign: TextAlign.center),
            if (actionLabel != null) ...[
              const SizedBox(height: 12),
              FilledButton.tonal(onPressed: onAction, child: Text(actionLabel!)),
            ],
          ],
        ),
      ),
    );
  }
}

/// Bar "sedang diputar di ABOT" + kontrol + volume.
class _NowPlayingBar extends StatelessWidget {
  const _NowPlayingBar();

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<MusicController>();
    final device = context.watch<AbotDeviceState>();
    final scheme = Theme.of(context).colorScheme;

    final error = controller.error;
    final item = controller.current;
    final external = controller.externalTitle;
    if (item == null && external == null && error == null) {
      return const SizedBox.shrink();
    }

    final title = item?.title ?? external ?? 'Musik';
    final statusText = switch (controller.state) {
      AbotMusicState.loading => 'Memuat di ABOT...',
      AbotMusicState.playing => item?.live == true ? 'Siaran langsung di ABOT' : 'Diputar di ABOT',
      AbotMusicState.paused => 'Dijeda',
      AbotMusicState.idle => 'Berhenti',
    };
    final playing = controller.state == AbotMusicState.playing;
    final volume = device.volumeLevel;

    return Material(
      color: scheme.surfaceContainerHigh,
      elevation: 6,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 8, 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8, right: 8),
                  child: Row(
                    children: [
                      Icon(Icons.error_outline, size: 18, color: scheme.error),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(error, style: TextStyle(color: scheme.error, fontSize: 13)),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: controller.clearError,
                      ),
                    ],
                  ),
                ),
              Row(
                children: [
                  if (controller.state == AbotMusicState.loading)
                    const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.4),
                    )
                  else
                    Icon(Icons.speaker, color: scheme.primary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          statusText,
                          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Sebelumnya',
                    onPressed: controller.hasPrevious ? controller.previous : null,
                    icon: const Icon(Icons.skip_previous),
                  ),
                  IconButton.filled(
                    tooltip: playing ? 'Jeda' : 'Putar',
                    onPressed: controller.togglePause,
                    icon: Icon(playing ? Icons.pause : Icons.play_arrow),
                  ),
                  IconButton(
                    tooltip: 'Berikutnya',
                    onPressed: controller.hasNext ? controller.next : null,
                    icon: const Icon(Icons.skip_next),
                  ),
                  IconButton(
                    tooltip: 'Stop',
                    onPressed: controller.isActive ? controller.stop : null,
                    icon: const Icon(Icons.stop),
                  ),
                ],
              ),
              Row(
                children: [
                  Icon(Icons.volume_down, size: 20, color: scheme.onSurfaceVariant),
                  Expanded(
                    child: Slider(
                      value: (volume ?? 3).toDouble(),
                      min: 0,
                      max: AbotDeviceState.volumeMax.toDouble(),
                      divisions: AbotDeviceState.volumeMax,
                      label: 'Volume ${volume ?? 3}',
                      onChanged: device.isOnline
                          ? (value) {
                              try {
                                device.setVolume(value.round());
                              } on StateError {
                                // ABOT terputus; slider kembali saat online.
                              }
                            }
                          : null,
                    ),
                  ),
                  Icon(Icons.volume_up, size: 20, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 8),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
