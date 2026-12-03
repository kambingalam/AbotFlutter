import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/abot_device_state.dart';
import 'abot_tab_screen.dart';
import 'history_tab_screen.dart';
import 'home_screen.dart';

/// Kerangka utama app: tab Peta, ABOT, dan Riwayat.
class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _index = 0;

  /// Naik setiap tab Riwayat dibuka agar daftarnya segar.
  int _historyRefresh = 0;

  void _select(int index) {
    setState(() {
      if (index == 2 && _index != 2) _historyRefresh++;
      _index = index;
    });
  }

  @override
  Widget build(BuildContext context) {
    final abotReady = context.select<AbotDeviceState, bool>(
      (device) => device.isOnline,
    );

    return PopScope(
      // Tombol kembali di tab lain: kembali ke Peta dulu.
      canPop: _index == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _index != 0) _select(0);
      },
      child: Scaffold(
        body: IndexedStack(
          index: _index,
          children: [
            const HomeScreen(),
            const AbotTabScreen(),
            HistoryTabScreen(refreshToken: _historyRefresh),
          ],
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _index,
          onDestinationSelected: _select,
          height: 72,
          destinations: [
            const NavigationDestination(
              icon: Icon(Icons.map_outlined),
              selectedIcon: Icon(Icons.map),
              label: 'Peta',
            ),
            NavigationDestination(
              icon: Badge(
                isLabelVisible: !abotReady,
                smallSize: 8,
                child: const Icon(Icons.smart_toy_outlined),
              ),
              selectedIcon: const Icon(Icons.smart_toy),
              label: 'ABOT',
            ),
            const NavigationDestination(
              icon: Icon(Icons.history_outlined),
              selectedIcon: Icon(Icons.history),
              label: 'Riwayat',
            ),
          ],
        ),
      ),
    );
  }
}
