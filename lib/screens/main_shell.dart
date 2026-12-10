import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/abot_device_state.dart';
import 'history_tab_screen.dart';
import 'home_screen.dart';
import 'music_screen.dart';
import 'settings_screen.dart';

/// Tab di navbar bawah.
///
/// Kontrol ABOT saat berkendara ada di dock tab Peta; urusan perangkat
/// (pairing, firmware, log) ada di tab Pengaturan. Tidak ada tab ABOT
/// terpisah agar tampilan yang sama tidak muncul dua kali.
enum ShellTab { map, music, history, settings }

/// Pindah tab dari mana saja (mis. tombol "Atur" di panel atau peringatan).
class ShellNavigation {
  ShellNavigation._();

  static final ValueNotifier<ShellTab> current = ValueNotifier(ShellTab.map);

  /// Tutup halaman/lembar yang terbuka di atas shell, lalu pindah tab.
  static void go(BuildContext context, ShellTab tab) {
    Navigator.of(context).popUntil((route) => route.isFirst);
    current.value = tab;
  }
}

/// Kerangka utama app: tab Peta, Musik, Riwayat, dan Pengaturan.
class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  /// Naik setiap tab Riwayat dibuka agar daftarnya segar.
  int _historyRefresh = 0;

  ShellTab get _tab => ShellNavigation.current.value;

  @override
  void initState() {
    super.initState();
    ShellNavigation.current.value = ShellTab.map;
    ShellNavigation.current.addListener(_onTabChanged);
  }

  @override
  void dispose() {
    ShellNavigation.current.removeListener(_onTabChanged);
    super.dispose();
  }

  void _onTabChanged() {
    if (!mounted) return;
    setState(() {
      if (_tab == ShellTab.history) _historyRefresh++;
    });
  }

  void _select(int index) {
    ShellNavigation.current.value = ShellTab.values[index];
  }

  @override
  Widget build(BuildContext context) {
    final abotReady = context.select<AbotDeviceState, bool>(
      (device) => device.isOnline,
    );

    return PopScope(
      // Tombol kembali di tab lain: kembali ke Peta dulu.
      canPop: _tab == ShellTab.map,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _tab != ShellTab.map) _select(0);
      },
      child: Scaffold(
        body: IndexedStack(
          index: _tab.index,
          children: [
            const HomeScreen(),
            const MusicScreen(asTab: true),
            HistoryTabScreen(refreshToken: _historyRefresh),
            const SettingsScreen(asTab: true),
          ],
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _tab.index,
          onDestinationSelected: _select,
          height: 72,
          destinations: [
            const NavigationDestination(
              icon: Icon(Icons.map_outlined),
              selectedIcon: Icon(Icons.map),
              label: 'Peta',
            ),
            const NavigationDestination(
              icon: Icon(Icons.library_music_outlined),
              selectedIcon: Icon(Icons.library_music),
              label: 'Musik',
            ),
            const NavigationDestination(
              icon: Icon(Icons.history_outlined),
              selectedIcon: Icon(Icons.history),
              label: 'Riwayat',
            ),
            NavigationDestination(
              icon: Badge(
                isLabelVisible: !abotReady,
                smallSize: 8,
                child: const Icon(Icons.settings_outlined),
              ),
              selectedIcon: const Icon(Icons.settings),
              label: 'Pengaturan',
            ),
          ],
        ),
      ),
    );
  }
}
