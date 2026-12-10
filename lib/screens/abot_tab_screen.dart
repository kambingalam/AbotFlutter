import 'package:flutter/material.dart';

import '../widgets/abot_panel.dart';
import 'ble_diagnostic_screen.dart';
import 'device_log_screen.dart';
import 'music_screen.dart';
import 'settings_screen.dart';

/// Tab ABOT: kondisi, kontrol, dan menu perangkat.
class AbotTabScreen extends StatelessWidget {
  const AbotTabScreen({super.key});

  void _push(BuildContext context, Widget page) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('ABOT')),
      body: AbotPanel(
        showHandle: false,
        footer: [
          const SizedBox(height: 20),
          Text(
            'Perangkat',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 6),
          Card(
            margin: EdgeInsets.zero,
            elevation: 0,
            color: scheme.surfaceContainerHigh,
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.queue_music),
                  title: const Text('Musik ke ABOT'),
                  subtitle: const Text('Pilih radio atau lagu di HP, diputar speaker ABOT'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _push(context, const MusicScreen()),
                ),
                ListTile(
                  leading: const Icon(Icons.receipt_long_outlined),
                  title: const Text('Log perangkat'),
                  subtitle: const Text('Catatan kejadian dari ABOT'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _push(context, const DeviceLogScreen()),
                ),
                ListTile(
                  leading: const Icon(Icons.bluetooth_searching),
                  title: const Text('Diagnostik Bluetooth'),
                  subtitle: const Text('Uji koneksi langsung lewat BLE'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _push(context, const BleDiagnosticScreen()),
                ),
                ListTile(
                  leading: const Icon(Icons.settings_outlined),
                  title: const Text('Pengaturan'),
                  subtitle: const Text('Token, suara, tema, simulator'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _push(context, const SettingsScreen()),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
