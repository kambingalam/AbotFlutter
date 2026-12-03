import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../screens/conversation_screen.dart';
import '../screens/settings_screen.dart';
import '../services/abot_check.dart';
import '../services/abot_conversation_service.dart';
import '../services/abot_device_state.dart';
import '../services/abot_mqtt_service.dart';
import '../theme/app_theme.dart';
import 'abot_dock.dart';
import 'firmware_ota_card.dart';
import 'play_link_dialog.dart';

/// Isi lengkap kondisi & kontrol ABOT.
///
/// Dipakai di lembar bawah beranda (dock ditarik ke atas) dan di tab ABOT.
/// Semua data berasal dari heartbeat/status firmware lewat [AbotDeviceState].
class AbotPanel extends StatefulWidget {
  /// Controller gulir dari DraggableScrollableSheet (null = tab biasa).
  final ScrollController? scrollController;

  /// Tampilkan pegangan geser di atas (untuk lembar bawah).
  final bool showHandle;

  /// Widget tambahan di bagian bawah (mis. menu di tab ABOT).
  final List<Widget> footer;

  const AbotPanel({
    super.key,
    this.scrollController,
    this.showHandle = true,
    this.footer = const [],
  });

  /// Batas memori sama dengan firmware (blok internal terbesar).
  static const int heapCriticalBytes = 15000;
  static const int heapWarningBytes = 25000;

  @override
  State<AbotPanel> createState() => _AbotPanelState();
}

class _AbotPanelState extends State<AbotPanel> {
  bool _checking = false;
  AbotCheckResult? _checkResult;

  /// Nilai slider selama digeser (dikirim saat jari dilepas).
  double? _draggingVolume;

  Future<void> _check() async {
    if (_checking) return;

    setState(() {
      _checking = true;
      _checkResult = null;
    });

    final result = await runAbotCheck(
      device: context.read<AbotDeviceState>(),
      mqtt: context.read<AbotMqttService>(),
    );

    if (!mounted) return;
    setState(() {
      _checking = false;
      _checkResult = result;
    });
  }

  void _send(void Function(AbotDeviceState device) action, {String? ok}) {
    final messenger = ScaffoldMessenger.maybeOf(context);

    try {
      action(context.read<AbotDeviceState>());
      if (ok != null) {
        messenger?.showSnackBar(SnackBar(content: Text(ok)));
      }
    } catch (error) {
      final message = error is StateError ? error.message : '$error';
      messenger?.showSnackBar(
        SnackBar(content: Text('Gagal kirim ke ABOT: $message')),
      );
    }
  }

  Future<void> _playLink() async {
    final url = await showPlayLinkDialog(context);
    if (!mounted || url == null) return;
    _send((device) => device.playUrl(url), ok: 'Perintah putar terkirim');
  }

  void _push(Widget page) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
  }

  void _openUpdate() {
    _push(
      Scaffold(
        appBar: AppBar(title: const Text('Pembaruan firmware')),
        body: ListView(
          padding: const EdgeInsets.all(AppSpacing.lg),
          children: const [FirmwareOtaCard()],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final device = context.watch<AbotDeviceState>();
    final unread = context.select<AbotConversationService, int>(
      (chat) => chat.unread,
    );

    return ListView(
      controller: widget.scrollController,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        if (widget.showHandle) const _Handle(),
        _header(context, device),
        const SizedBox(height: 14),
        _tiles(context, device),
        if (_abnormalReset(device.resetReason) case final reset?) ...[
          const SizedBox(height: 10),
          _notice(context, Icons.restart_alt, reset, AppColors.warning),
        ],
        const SizedBox(height: 12),
        _volume(context, device),
        const SizedBox(height: 10),
        _music(context, device),
        const SizedBox(height: 12),
        _actions(context, unread),
        if (_checkResult case final result?) ...[
          const SizedBox(height: 10),
          _notice(
            context,
            result.ok ? Icons.check_circle : Icons.error_outline,
            result.message,
            result.ok ? AppColors.success : AppColors.destination,
          ),
        ],
        ...widget.footer,
      ],
    );
  }

  // ------------------------------------------------------------------
  // Bagian
  // ------------------------------------------------------------------
  Widget _header(BuildContext context, AbotDeviceState device) {
    final scheme = Theme.of(context).colorScheme;
    final info = AbotStatusInfo.of(device);

    final details = <String>[];
    if (device.firmwareVersion != null) {
      details.add('Firmware ${device.firmwareVersion}');
    }
    if (info.ready && device.uptimeSeconds != null) {
      details.add('menyala ${AbotFormat.uptime(device.uptimeSeconds)}');
    } else if (!info.ready && device.lastSeen != null) {
      details.add('terakhir terlihat ${AbotFormat.clock(device.lastSeen!)}');
    }

    return Row(
      children: [
        AbotAvatar(device: device, size: 58),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                info.title,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: scheme.onSurface,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                details.isEmpty ? 'Belum ada data dari ABOT' : details.join(' · '),
                style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _tiles(BuildContext context, AbotDeviceState device) {
    final hasData = device.firmwareVersion != null || device.uptimeSeconds != null;

    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 10,
      crossAxisSpacing: 10,
      childAspectRatio: 1.45,
      children: [
        _batteryTile(device),
        _wifiTile(device),
        _speakerTile(device, hasData),
        _memoryTile(device),
      ],
    );
  }

  Widget _batteryTile(AbotDeviceState device) {
    if (!device.batteryKnown) {
      return const _Tile(
        icon: Icons.battery_unknown,
        label: 'Baterai',
        value: '-',
        caption: 'Belum ada data',
      );
    }
    final percent = AbotFormat.batteryPercent(device);
    if (percent == null) {
      return const _Tile(
        icon: Icons.battery_unknown,
        label: 'Baterai',
        value: 'Tanpa sensor',
        caption: 'Pembagi tegangan belum terpasang',
        smallValue: true,
      );
    }

    final color = AbotFormat.batteryColor(percent);
    final millivolts = device.batteryMilliVolts;
    final volts = millivolts == null
        ? ''
        : ' · ${(millivolts / 1000).toStringAsFixed(2)} V';

    return _Tile(
      icon: device.batteryCharging ? Icons.battery_charging_full : Icons.battery_std,
      iconColor: color,
      label: 'Baterai',
      value: '$percent%',
      progress: percent / 100,
      progressColor: color,
      caption: (device.batteryCharging ? 'Sedang dicas' : 'Tidak dicas') + volts,
    );
  }

  Widget _wifiTile(AbotDeviceState device) {
    final wifi = AbotFormat.wifi(device.wifiRssi);
    if (wifi == null) {
      return const _Tile(
        icon: Icons.wifi_off,
        label: 'Sinyal WiFi',
        value: '-',
        caption: 'Belum ada data',
      );
    }
    return _Tile(
      icon: Icons.wifi,
      iconColor: wifi.color,
      label: 'Sinyal WiFi',
      value: wifi.label,
      caption: '${device.wifiRssi} dBm',
    );
  }

  Widget _speakerTile(AbotDeviceState device, bool hasData) {
    final amp = device.amplifierOn;
    return _Tile(
      icon: Icons.speaker,
      iconColor: AppColors.primary,
      label: 'Speaker',
      value: amp == null ? '-' : (amp ? 'Aktif' : 'Hemat'),
      caption: amp == null
          ? (hasData ? 'Status penguat tidak dikirim' : 'Belum ada data')
          : (amp ? 'Sedang memutar suara' : 'Mati otomatis saat diam'),
    );
  }

  Widget _memoryTile(AbotDeviceState device) {
    final block = device.largestBlock;
    if (device.freeHeap == null) {
      return const _Tile(
        icon: Icons.memory,
        label: 'Memori',
        value: '-',
        caption: 'Belum ada data',
      );
    }

    final String value;
    final Color color;
    if (block == null) {
      value = 'OK';
      color = Colors.grey;
    } else if (block < AbotPanel.heapCriticalBytes) {
      value = 'Kritis';
      color = AppColors.destination;
    } else if (block < AbotPanel.heapWarningBytes) {
      value = 'Menipis';
      color = AppColors.warning;
    } else {
      value = 'Sehat';
      color = AppColors.success;
    }

    final psram = device.freePsram;
    final caption = psram == null
        ? 'RAM ${(device.freeHeap! / 1024).round()} KB bebas'
        : 'PSRAM ${(psram / 1048576).toStringAsFixed(1).replaceAll('.', ',')} MB bebas';

    return _Tile(
      icon: Icons.memory,
      iconColor: color,
      label: 'Memori',
      value: value,
      caption: caption,
    );
  }

  Widget _volume(BuildContext context, AbotDeviceState device) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = device.isOnline;
    const max = AbotDeviceState.volumeMax;
    final level = device.volumeLevel;
    final shown = _draggingVolume ?? (level ?? 0).toDouble();

    void step(int delta) {
      final next = ((level ?? 3) + delta).clamp(0, max);
      _send((d) => d.setVolume(next));
    }

    return _Section(
      child: Column(
        children: [
          Row(
            children: [
              Icon(Icons.volume_up, size: 18, color: scheme.onSurfaceVariant),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Volume suara ABOT',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurface,
                  ),
                ),
              ),
              Text(
                _draggingVolume != null
                    ? AbotFormat.volume(_draggingVolume!.round())
                    : AbotFormat.volume(level),
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: scheme.primary,
                ),
              ),
            ],
          ),
          Row(
            children: [
              _RoundButton(
                icon: Icons.remove,
                tooltip: 'Kecilkan',
                onTap: enabled && (level ?? 1) > 0 ? () => step(-1) : null,
              ),
              Expanded(
                child: Slider(
                  value: shown.clamp(0, max.toDouble()),
                  min: 0,
                  max: max.toDouble(),
                  divisions: max,
                  onChanged: enabled
                      ? (value) => setState(() => _draggingVolume = value)
                      : null,
                  onChangeEnd: enabled
                      ? (value) {
                          setState(() => _draggingVolume = null);
                          _send((d) => d.setVolume(value.round()));
                        }
                      : null,
                ),
              ),
              _RoundButton(
                icon: Icons.add,
                tooltip: 'Keraskan',
                onTap: enabled && (level ?? 0) < max ? () => step(1) : null,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _music(BuildContext context, AbotDeviceState device) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = device.isOnline;
    final playing = device.musicRequested;

    return _Section(
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              gradient: const LinearGradient(
                colors: [Color(0xFF7E57C2), AppColors.primary],
              ),
            ),
            child: const Icon(Icons.music_note, color: Colors.white),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  playing ? 'Musik diputar di ABOT' : 'Musik',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurface,
                  ),
                ),
                Text(
                  playing
                      ? 'Tekan stop untuk menghentikan'
                      : 'Putar lagu dari link di speaker ABOT',
                  style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          IconButton.filled(
            tooltip: playing ? 'Hentikan musik' : 'Putar dari link',
            onPressed: !enabled
                ? null
                : (playing
                    ? () => _send((d) => d.stopMusic(), ok: 'Perintah stop terkirim')
                    : _playLink),
            icon: Icon(playing ? Icons.stop_rounded : Icons.play_arrow_rounded),
          ),
        ],
      ),
    );
  }

  Widget _actions(BuildContext context, int unread) {
    return Row(
      children: [
        Expanded(
          child: _ActionButton(
            icon: Icons.refresh,
            label: 'Cek ABOT',
            busy: _checking,
            onTap: _check,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _ActionButton(
            icon: Icons.forum_outlined,
            label: 'Obrolan',
            badge: unread,
            onTap: () => _push(const ConversationScreen()),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _ActionButton(
            icon: Icons.system_update_alt,
            label: 'Pembaruan',
            onTap: _openUpdate,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _ActionButton(
            icon: Icons.settings_outlined,
            label: 'Atur',
            onTap: () => _push(const SettingsScreen()),
          ),
        ),
      ],
    );
  }

  Widget _notice(BuildContext context, IconData icon, String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Theme.of(context).colorScheme.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Teks peringatan bila restart terakhir tidak normal (crash/macet/drop).
  static String? _abnormalReset(String? code) {
    switch (code) {
      case 'panic':
        return 'Restart terakhir karena crash (panic). Cek Log Perangkat.';
      case 'int_wdt':
      case 'task_wdt':
      case 'wdt':
        return 'Restart terakhir karena macet (watchdog). Cek Log Perangkat.';
      case 'brownout':
        return 'Restart terakhir karena tegangan turun. Periksa baterai/kabel daya.';
      default:
        return null;
    }
  }
}

// ----------------------------------------------------------------------
// Komponen kecil
// ----------------------------------------------------------------------
class _Handle extends StatelessWidget {
  const _Handle();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: 40,
        height: 5,
        margin: const EdgeInsets.only(top: 2, bottom: 14),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.outlineVariant,
          borderRadius: BorderRadius.circular(3),
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  final Widget child;

  const _Section({required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(16),
      ),
      child: child,
    );
  }
}

class _Tile extends StatelessWidget {
  final IconData icon;
  final Color? iconColor;
  final String label;
  final String value;
  final String caption;
  final double? progress;
  final Color? progressColor;
  final bool smallValue;

  const _Tile({
    required this.icon,
    required this.label,
    required this.value,
    required this.caption,
    this.iconColor,
    this.progress,
    this.progressColor,
    this.smallValue = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Icon(icon, size: 17, color: iconColor ?? scheme.onSurfaceVariant),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: smallValue ? 16 : 22,
              fontWeight: FontWeight.w800,
              color: scheme.onSurface,
            ),
          ),
          if (progress != null)
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: progress!.clamp(0, 1),
                minHeight: 5,
                color: progressColor,
                backgroundColor: scheme.outlineVariant.withValues(alpha: 0.5),
              ),
            ),
          Text(
            caption,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  const _RoundButton({required this.icon, required this.tooltip, this.onTap});

  @override
  Widget build(BuildContext context) {
    return IconButton.outlined(
      tooltip: tooltip,
      onPressed: onTap,
      icon: Icon(icon, size: 20),
    );
  }
}

class _ActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final int badge;
  final bool busy;

  const _ActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.badge = 0,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: busy ? null : onTap,
        child: Container(
          height: 76,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: scheme.outlineVariant, width: 1.5),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Badge(
                isLabelVisible: badge > 0,
                label: Text(badge > 9 ? '9+' : '$badge'),
                child: busy
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.4),
                      )
                    : Icon(icon, color: scheme.primary),
              ),
              const SizedBox(height: 6),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: scheme.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
