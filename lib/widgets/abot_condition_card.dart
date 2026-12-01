import 'package:flutter/material.dart';

import '../services/abot_device_state.dart';
import '../theme/app_theme.dart';

/// Kartu "Kondisi ABOT" di beranda.
///
/// Data dari [AbotDeviceState] (heartbeat firmware 3.53.2, tiap 10 detik).
/// Bentuk ringkas: satu baris ringkasan. Tap untuk membuka rincian.
class AbotConditionCard extends StatefulWidget {
  final AbotDeviceState device;

  /// Kirim ping ke ABOT. Null = tombol disembunyikan.
  final VoidCallback? onPing;
  final bool pinging;

  /// Hasil ping terakhir, mis. "PONG 180 ms" atau "Tidak ada PONG".
  final String? pingResult;

  /// Ubah volume ke level baru (0..AbotDeviceState.volumeMax).
  final ValueChanged<int>? onVolumeChanged;

  /// Buka dialog putar dari link.
  final VoidCallback? onPlayLink;

  /// Hentikan musik.
  final VoidCallback? onStopMusic;

  const AbotConditionCard({
    super.key,
    required this.device,
    this.onPing,
    this.pinging = false,
    this.pingResult,
    this.onVolumeChanged,
    this.onPlayLink,
    this.onStopMusic,
  });

  /// Sama dengan HEAP_CRITICAL_BYTES di firmware (blok internal terbesar).
  static const int heapCriticalBytes = 15000;
  static const int heapWarningBytes = 25000;

  @override
  State<AbotConditionCard> createState() => _AbotConditionCardState();
}

class _AbotConditionCardState extends State<AbotConditionCard> {
  bool _expanded = false;

  // ------------------------------------------------------------------
  // Format nilai
  // ------------------------------------------------------------------
  static String _uptime(int? seconds) {
    if (seconds == null) return '-';
    final d = Duration(seconds: seconds);
    if (d.inDays > 0) return '${d.inDays} h ${d.inHours % 24} j';
    if (d.inHours > 0) return '${d.inHours} j ${d.inMinutes % 60} m';
    if (d.inMinutes > 0) return '${d.inMinutes} m ${d.inSeconds % 60} d';
    return '${d.inSeconds} d';
  }

  static ({String text, Color color}) _wifi(int? rssi) {
    if (rssi == null || rssi == 0) {
      return (text: '-', color: Colors.grey);
    }
    if (rssi >= -60) return (text: 'Kuat ($rssi dBm)', color: AppColors.success);
    if (rssi >= -72) {
      return (text: 'Sedang ($rssi dBm)', color: AppColors.warning);
    }
    return (text: 'Lemah ($rssi dBm)', color: AppColors.destination);
  }

  static ({String text, Color color}) _battery(AbotDeviceState d) {
    if (!d.batteryKnown) return (text: '-', color: Colors.grey);
    if (!d.batteryHasSensor || d.batteryPercent == null) {
      return (text: 'Tanpa sensor', color: Colors.grey);
    }

    final pct = d.batteryPercent!;
    final mv = d.batteryMilliVolts;
    final volts = mv == null ? '' : ' · ${(mv / 1000).toStringAsFixed(2)} V';
    final color = pct < 20
        ? AppColors.destination
        : (pct < 50 ? AppColors.warning : AppColors.success);
    return (text: '$pct%$volts', color: color);
  }

  static ({String text, Color color}) _resetReason(String? code) {
    switch (code) {
      case null:
        return (text: '-', color: Colors.grey);
      case 'poweron':
        return (text: 'Nyala normal', color: AppColors.success);
      case 'sw':
        return (text: 'Restart software', color: AppColors.success);
      case 'deepsleep':
        return (text: 'Bangun dari tidur', color: AppColors.success);
      case 'panic':
        return (text: 'Crash (panic)', color: AppColors.destination);
      case 'int_wdt':
      case 'task_wdt':
      case 'wdt':
        return (text: 'Macet (watchdog)', color: AppColors.destination);
      case 'brownout':
        return (text: 'Tegangan turun', color: AppColors.destination);
      default:
        return (text: 'Lainnya ($code)', color: AppColors.warning);
    }
  }

  static ({String text, Color color}) _memory(AbotDeviceState d) {
    final heap = d.freeHeap;
    final block = d.largestBlock;
    if (heap == null) return (text: '-', color: Colors.grey);

    final heapKb = (heap / 1024).round();
    if (block == null) return (text: '$heapKb KB bebas', color: Colors.grey);

    final blockKb = (block / 1024).round();
    final color = block < AbotConditionCard.heapCriticalBytes
        ? AppColors.destination
        : (block < AbotConditionCard.heapWarningBytes
              ? AppColors.warning
              : AppColors.success);
    return (text: '$heapKb KB · blok $blockKb KB', color: color);
  }

  static String _trip(AbotDeviceState d) {
    if (d.tripActive == true) {
      return d.routeActive == true ? 'Trip aktif' : 'Trip aktif, rute kosong';
    }
    return d.routeActive == true ? 'Rute tersimpan' : 'Tidak ada trip';
  }

  // ------------------------------------------------------------------
  // UI
  // ------------------------------------------------------------------
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surface = theme.colorScheme.surface;
    final device = widget.device;
    final hasData = device.firmwareVersion != null || device.uptimeSeconds != null;

    final wifi = _wifi(device.wifiRssi);
    final battery = _battery(device);

    return Material(
      color: surface,
      elevation: 3,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.md),
        onTap: hasData ? () => setState(() => _expanded = !_expanded) : null,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ---------------- Judul ----------------
              Row(
                children: [
                  const Icon(Icons.memory, color: AppColors.primary),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Kondisi ABOT',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                  if (device.firmwareVersion != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(AppRadius.pill),
                      ),
                      child: Text(
                        'FW ${device.firmwareVersion}',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppColors.primary,
                        ),
                      ),
                    ),
                  if (hasData) ...[
                    const SizedBox(width: 4),
                    Icon(
                      _expanded ? Icons.expand_less : Icons.expand_more,
                      color: Colors.grey,
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 8),

              // ---------------- Isi ----------------
              if (!hasData)
                Text(
                  device.isOnline
                      ? 'Menunggu heartbeat pertama dari ABOT...'
                      : 'Belum ada data. Nyalakan ABOT dan pastikan '
                            'tersambung ke WiFi.',
                  style: theme.textTheme.bodySmall,
                )
              else if (!_expanded)
                // Ringkasan satu baris.
                Wrap(
                  spacing: 14,
                  runSpacing: 4,
                  children: [
                    _inline(Icons.schedule, _uptime(device.uptimeSeconds),
                        Colors.grey.shade700),
                    _inline(Icons.wifi, wifi.text, wifi.color),
                    _inline(Icons.battery_std, battery.text, battery.color),
                  ],
                )
              else
                _details(device, wifi, battery),

              if (hasData && !device.isOnline) ...[
                const SizedBox(height: 6),
                Text(
                  'Data terakhir — ABOT sedang tidak terhubung',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: AppColors.warning,
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ],

              // ---------------- Audio ----------------
              if (hasData && widget.onVolumeChanged != null) ...[
                const SizedBox(height: 6),
                const Divider(height: 1),
                const SizedBox(height: 4),
                _audioControls(device),
              ],

              // ---------------- Ping ----------------
              if (widget.onPing != null) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.pingResult ?? 'Uji respons ABOT',
                        style: theme.textTheme.bodySmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: widget.pinging ? null : widget.onPing,
                      icon: widget.pinging
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.network_ping, size: 18),
                      label: const Text('Ping'),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _details(
    AbotDeviceState device,
    ({String text, Color color}) wifi,
    ({String text, Color color}) battery,
  ) {
    final reset = _resetReason(device.resetReason);
    final memory = _memory(device);
    final amp = device.amplifierOn;

    return Column(
      children: [
        _row(Icons.schedule, 'Menyala', _uptime(device.uptimeSeconds),
            Colors.grey.shade700),
        _row(Icons.wifi, 'Sinyal WiFi', wifi.text, wifi.color),
        _row(Icons.battery_std, 'Baterai', battery.text, battery.color),
        _row(
          Icons.volume_up,
          'Penguat speaker',
          amp == null ? '-' : (amp ? 'Aktif' : 'Hemat daya'),
          amp == true ? AppColors.success : Colors.grey.shade700,
        ),
        _row(Icons.route, 'Navigasi', _trip(device), Colors.grey.shade700),
        _row(Icons.restart_alt, 'Restart terakhir', reset.text, reset.color),
        _row(Icons.sd_storage, 'Memori', memory.text, memory.color),
      ],
    );
  }

  Widget _audioControls(AbotDeviceState device) {
    final enabled = device.isOnline;
    final level = device.volumeLevel;
    const max = AbotDeviceState.volumeMax;

    final String label;
    if (level == null) {
      label = 'Volume -';
    } else if (level == 0) {
      label = 'Bisu';
    } else {
      label = 'Volume $level/$max';
    }

    void change(int delta) {
      final current = level ?? 3;
      widget.onVolumeChanged?.call(current + delta);
    }

    return Row(
      children: [
        IconButton(
          tooltip: 'Kecilkan',
          visualDensity: VisualDensity.compact,
          onPressed: enabled && (level == null || level > 0)
              ? () => change(-1)
              : null,
          icon: Icon(level == 0 ? Icons.volume_off : Icons.volume_down),
        ),
        Text(
          label,
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
        ),
        IconButton(
          tooltip: 'Keraskan',
          visualDensity: VisualDensity.compact,
          onPressed: enabled && (level == null || level < max)
              ? () => change(1)
              : null,
          icon: const Icon(Icons.volume_up),
        ),
        const Spacer(),
        if (device.musicRequested)
          IconButton(
            tooltip: 'Hentikan musik',
            visualDensity: VisualDensity.compact,
            onPressed: enabled ? widget.onStopMusic : null,
            icon: const Icon(Icons.stop_circle_outlined),
          ),
        IconButton(
          tooltip: 'Putar dari link',
          visualDensity: VisualDensity.compact,
          onPressed: enabled ? widget.onPlayLink : null,
          icon: Icon(
            Icons.music_note,
            color: device.musicRequested ? AppColors.primary : null,
          ),
        ),
      ],
    );
  }

  Widget _inline(IconData icon, String text, Color color) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: color),
        const SizedBox(width: 4),
        Text(
          text,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: color,
          ),
        ),
      ],
    );
  }

  Widget _row(IconData icon, String label, String value, Color color) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Icon(icon, size: 16, color: Colors.grey.shade600),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: const TextStyle(fontSize: 12),
            ),
          ),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
