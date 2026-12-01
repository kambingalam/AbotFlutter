import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../services/abot_log_service.dart';
import '../theme/app_theme.dart';

/// Log ABOT yang dikirim lewat MQTT ({"t":"log"}): untuk troubleshooting
/// tanpa kabel serial dan bahan laporan uji.
class DeviceLogScreen extends StatefulWidget {
  const DeviceLogScreen({super.key});

  @override
  State<DeviceLogScreen> createState() => _DeviceLogScreenState();
}

class _DeviceLogScreenState extends State<DeviceLogScreen> {
  final ScrollController _scroll = ScrollController();

  /// null = semua level.
  AbotLogLevel? _filter;
  bool _followNewest = true;
  int _lastCount = 0;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _scrollToEnd() {
    if (!_scroll.hasClients) return;
    _scroll.jumpTo(_scroll.position.maxScrollExtent);
  }

  Future<void> _copy(AbotLogService logs) async {
    final text = logs.exportText(only: _filter);
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Log disalin ke clipboard')),
    );
  }

  static String _clock(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }

  static Color _levelColor(AbotLogLevel level) {
    switch (level) {
      case AbotLogLevel.error:
        return AppColors.destination;
      case AbotLogLevel.warn:
        return AppColors.warning;
      case AbotLogLevel.info:
        return AppColors.primary;
      case AbotLogLevel.other:
        return Colors.grey;
    }
  }

  @override
  Widget build(BuildContext context) {
    final logs = context.watch<AbotLogService>();
    final visible = _filter == null
        ? logs.lines
        : logs.lines.where((l) => l.level == _filter).toList();

    if (visible.length != _lastCount) {
      _lastCount = visible.length;
      if (_followNewest) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _scrollToEnd();
        });
      }
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Log Perangkat ABOT'),
        actions: [
          IconButton(
            tooltip: _followNewest ? 'Berhenti ikuti log baru' : 'Ikuti log baru',
            onPressed: () => setState(() => _followNewest = !_followNewest),
            icon: Icon(
              _followNewest
                  ? Icons.vertical_align_bottom
                  : Icons.pause_circle_outline,
            ),
          ),
          IconButton(
            tooltip: 'Salin log',
            onPressed: visible.isEmpty ? null : () => _copy(logs),
            icon: const Icon(Icons.copy_all),
          ),
          IconButton(
            tooltip: 'Bersihkan',
            onPressed: logs.lines.isEmpty ? null : logs.clear,
            icon: const Icon(Icons.delete_sweep_outlined),
          ),
        ],
      ),
      body: Column(
        children: [
          // ---------------- Filter level ----------------
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.lg,
              vertical: AppSpacing.sm,
            ),
            child: Row(
              children: [
                _chip('Semua (${logs.lines.length})', null),
                _chip('Error (${logs.errorCount})', AbotLogLevel.error),
                _chip('Peringatan (${logs.warningCount})', AbotLogLevel.warn),
                _chip('Info', AbotLogLevel.info),
              ],
            ),
          ),
          const Divider(height: 1),

          // ---------------- Isi ----------------
          Expanded(
            child: visible.isEmpty
                ? _empty(logs.lines.isEmpty)
                : ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    itemCount: visible.length,
                    itemBuilder: (context, index) {
                      final line = visible[index];
                      final color = _levelColor(line.level);
                      return Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.lg,
                          vertical: 3,
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _clock(line.receivedAt),
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 11,
                                color: Colors.grey.shade600,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Container(
                              width: 44,
                              padding: const EdgeInsets.symmetric(vertical: 1),
                              decoration: BoxDecoration(
                                color: color.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                line.levelName,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: color,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: SelectableText(
                                line.message,
                                style: const TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _chip(String label, AbotLogLevel? level) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: _filter == level,
        onSelected: (_) => setState(() => _filter = level),
      ),
    );
  }

  Widget _empty(bool nothingAtAll) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Text(
          nothingAtAll
              ? 'Belum ada log dari ABOT.\n\nABOT mengirim log lewat MQTT setiap '
                    '±5 detik selama HP terhubung. Log yang terjadi sebelum '
                    'aplikasi tersambung tidak bisa diambil.'
              : 'Tidak ada log dengan level ini.',
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.grey.shade600),
        ),
      ),
    );
  }
}
