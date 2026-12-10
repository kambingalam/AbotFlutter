import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/music_item.dart';
import '../services/abot_device_state.dart';
import '../services/music_controller.dart';

/// Pilih lagu atau radio di HP, suaranya keluar dari speaker ABOT.
///
/// [asTab] = true saat dipakai sebagai tab Musik di navbar (tanpa tombol
/// kembali, judul besar). Bisa juga dibuka sebagai halaman biasa.
class MusicScreen extends StatefulWidget {
  const MusicScreen({super.key, this.asTab = false});

  final bool asTab;

  @override
  State<MusicScreen> createState() => _MusicScreenState();
}

class _MusicScreenState extends State<MusicScreen> {
  MusicSource _source = MusicSource.radio;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.asTab)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Musik',
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                    color: scheme.onSurface,
                  ),
                ),
                Text(
                  'Diputar lewat speaker ABOT',
                  style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        const _OfflineBanner(),
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 10, 16, 0),
          child: _NowPlayingCard(),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
          child: _SourceToggle(
            value: _source,
            onChanged: (source) => setState(() => _source = source),
          ),
        ),
        Expanded(
          child: IndexedStack(
            index: _source == MusicSource.radio ? 0 : 1,
            children: const [
              _CatalogTab(kind: MusicSource.radio),
              _CatalogTab(kind: MusicSource.audius),
            ],
          ),
        ),
      ],
    );

    if (widget.asTab) {
      return Scaffold(body: SafeArea(bottom: false, child: body));
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Musik ke ABOT')),
      body: body,
    );
  }
}

/// Pilihan sumber musik: Radio | Lagu.
class _SourceToggle extends StatelessWidget {
  const _SourceToggle({required this.value, required this.onChanged});

  final MusicSource value;
  final ValueChanged<MusicSource> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    Widget option(MusicSource source, IconData icon, String label) {
      final selected = value == source;
      return Expanded(
        child: Material(
          color: selected ? _cardColor(context) : Colors.transparent,
          borderRadius: BorderRadius.circular(18),
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () => onChanged(source),
            child: SizedBox(
              height: 38,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    icon,
                    size: 18,
                    color: selected ? scheme.primary : scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: selected ? scheme.primary : scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Row(
        children: [
          option(MusicSource.radio, Icons.radio, 'Radio'),
          option(MusicSource.audius, Icons.library_music_outlined, 'Lagu'),
        ],
      ),
    );
  }
}

/// Warna kartu: putih di tema terang, abu gelap di tema gelap.
Color _cardColor(BuildContext context) {
  final theme = Theme.of(context);
  return theme.brightness == Brightness.dark ? theme.colorScheme.surfaceContainerHigh : Colors.white;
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

class _CatalogTabState extends State<_CatalogTab> with AutomaticKeepAliveClientMixin {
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
      final items = _isRadio ? await catalog.radioStations(query: query) : await catalog.searchSongs(query);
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
              hintText: _isRadio ? 'Cari stasiun (mis. Prambors, RRI, Medan)' : 'Cari judul atau artis',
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
              fillColor: _cardColor(context),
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
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 6, 16, 12),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: _cardColor(context),
        borderRadius: BorderRadius.circular(18),
      ),
      child: ListView.separated(
        padding: EdgeInsets.zero,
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
              selected && controller.state == AbotMusicState.playing ? Icons.graphic_eq : Icons.play_circle_outline,
              color: selected ? scheme.primary : scheme.onSurfaceVariant,
            ),
            onTap: () => controller.playQueue(_items, index),
          );
        },
      ),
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

/// Kartu biru "Sedang diputar di ABOT" + kontrol + volume.
class _NowPlayingCard extends StatelessWidget {
  const _NowPlayingCard();

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<MusicController>();
    final device = context.watch<AbotDeviceState>();
    const onCard = Colors.white;
    final onCardSoft = Colors.white.withValues(alpha: 0.78);

    final error = controller.error;
    final item = controller.current;
    final external = controller.externalTitle;
    final hasMusic = item != null || external != null;

    final title = item?.title ?? external ?? 'Belum ada musik';
    final subtitle = hasMusic
        ? [
            if (item?.artist.isNotEmpty ?? false) item!.artist,
            if (item?.live == true) 'Siaran langsung',
          ].join(' · ')
        : 'Pilih radio atau lagu di bawah';
    final statusText = switch (controller.state) {
      AbotMusicState.loading => 'MEMUAT DI ABOT...',
      AbotMusicState.playing => 'SEDANG DIPUTAR DI ABOT',
      AbotMusicState.paused => 'DIJEDA',
      AbotMusicState.idle => hasMusic ? 'BERHENTI' : 'MUSIK KE ABOT',
    };
    final playing = controller.state == AbotMusicState.playing;
    final volume = device.volumeLevel;
    const maxVolume = AbotDeviceState.volumeMax;

    void setVolume(int value) {
      try {
        device.setVolume(value.clamp(0, maxVolume));
      } on StateError {
        // ABOT terputus; tombol aktif lagi saat online.
      }
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 12, 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1E88E5), Color(0xFF1565C0)],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: controller.state == AbotMusicState.loading
                    ? const Padding(
                        padding: EdgeInsets.all(18),
                        child: CircularProgressIndicator(strokeWidth: 2.6),
                      )
                    : Icon(
                        item?.live == true || item == null ? Icons.radio : Icons.music_note,
                        size: 30,
                        color: const Color(0xFF1565C0),
                      ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      statusText,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.6,
                        color: onCardSoft,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: onCard,
                      ),
                    ),
                    if (subtitle.isNotEmpty)
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, color: onCardSoft),
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: [
                  const Icon(Icons.error_outline, size: 18, color: onCard),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(error, style: const TextStyle(color: onCard, fontSize: 13)),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    color: onCard,
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: controller.clearError,
                  ),
                ],
              ),
            ),
          const SizedBox(height: 6),
          Row(
            children: [
              IconButton(
                tooltip: 'Sebelumnya',
                color: onCard,
                disabledColor: Colors.white38,
                onPressed: controller.hasPrevious ? controller.previous : null,
                icon: const Icon(Icons.skip_previous_rounded),
              ),
              IconButton.filled(
                tooltip: playing ? 'Jeda' : 'Putar',
                style: IconButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: const Color(0xFF1565C0),
                  disabledBackgroundColor: Colors.white24,
                ),
                onPressed: hasMusic ? controller.togglePause : null,
                icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
              ),
              IconButton(
                tooltip: 'Berikutnya',
                color: onCard,
                disabledColor: Colors.white38,
                onPressed: controller.hasNext ? controller.next : null,
                icon: const Icon(Icons.skip_next_rounded),
              ),
              IconButton(
                tooltip: 'Stop',
                color: onCard,
                disabledColor: Colors.white38,
                onPressed: controller.isActive ? controller.stop : null,
                icon: const Icon(Icons.stop_rounded),
              ),
              const Spacer(),
              IconButton(
                tooltip: 'Kecilkan',
                color: onCard,
                disabledColor: Colors.white38,
                visualDensity: VisualDensity.compact,
                onPressed: device.isOnline && (volume ?? 1) > 0 ? () => setVolume((volume ?? 3) - 1) : null,
                icon: const Icon(Icons.volume_down_rounded),
              ),
              Text(
                '${volume ?? '-'}/$maxVolume',
                style: const TextStyle(fontWeight: FontWeight.w700, color: onCard),
              ),
              IconButton(
                tooltip: 'Keraskan',
                color: onCard,
                disabledColor: Colors.white38,
                visualDensity: VisualDensity.compact,
                onPressed: device.isOnline && (volume ?? 0) < maxVolume ? () => setVolume((volume ?? 3) + 1) : null,
                icon: const Icon(Icons.volume_up_rounded),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
