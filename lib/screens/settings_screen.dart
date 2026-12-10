import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/map_tiles.dart';
import '../services/abot_device_state.dart';
import '../services/abot_mqtt_service.dart';
import '../services/abot_log_service.dart';
import '../services/haptic_service.dart';
import '../services/ota_service.dart';
import '../services/settings_service.dart';
import '../services/trip_manager.dart';
import '../services/tts_service.dart';
import '../widgets/abot_dock.dart';
import '../widgets/firmware_ota_card.dart';
import '../widgets/play_link_dialog.dart';

import 'abot_onboarding_screen.dart';
import 'ble_diagnostic_screen.dart';
import 'device_log_screen.dart';

/// Pengaturan app + urusan perangkat ABOT (pairing, firmware, log).
///
/// [asTab] = true saat dipakai sebagai tab Pengaturan di navbar.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, this.asTab = false});

  final bool asTab;

  static const String _repoUrl = 'https://github.com/kambingalam/AbotFlutter';

  String _themeLabel(AppTheme theme) {
    switch (theme) {
      case AppTheme.light:
        return 'Terang';
      case AppTheme.dark:
        return 'Gelap';
      case AppTheme.system:
        return 'Ikuti sistem';
    }
  }

  Future<void> _editMqttToken(
    BuildContext context,
    SettingsService settings,
  ) async {
    final formKey = GlobalKey<FormState>();
    var draft = settings.mqttToken;

    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Token MQTT'),
        content: Form(
          key: formKey,
          child: TextFormField(
            initialValue: draft,
            autofocus: true,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            onChanged: (v) => draft = v,
            decoration: const InputDecoration(
              labelText: 'Token',
              helperText: 'Minimal 16 karakter, tanpa spasi. Samakan dengan SET auth=...',
            ),
            validator: (input) {
              final token = (input ?? '').trim();
              if (token.length < 16) return 'Minimal 16 karakter';
              if (token.length > 200) return 'Maksimal 200 karakter';
              if (RegExp(r'\s').hasMatch(token)) {
                return 'Tidak boleh ada spasi';
              }
              return null;
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState?.validate() ?? false) {
                Navigator.pop(dialogContext, draft.trim());
              }
            },
            child: const Text('Simpan'),
          ),
        ],
      ),
    );

    if (value == null) return;

    if (!context.mounted) return;

    final saved = await settings.setMqttToken(value);

    if (!context.mounted) return;
    if (saved) await _applyMqtt(context, settings);
    if (!context.mounted) return;

    _showMqttResult(context, saved, 'Token MQTT');
  }

  Future<void> _editMqttTopic(
    BuildContext context,
    SettingsService settings,
  ) async {
    final formKey = GlobalKey<FormState>();
    var draft = settings.mqttTopic;

    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Topik MQTT'),
        content: Form(
          key: formKey,
          child: TextFormField(
            initialValue: draft,
            autofocus: true,
            autocorrect: false,
            enableSuggestions: false,
            onChanged: (v) => draft = v,
            decoration: const InputDecoration(
              labelText: 'Basis topik',
              helperText: '8-80 karakter: huruf, angka, _ - /',
            ),
            validator: (input) {
              final topic = (input ?? '').trim();
              if (topic.length < 8 || topic.length > 80) {
                return 'Harus 8-80 karakter';
              }
              if (topic.startsWith('/') || topic.endsWith('/')) {
                return 'Jangan diawali atau diakhiri /';
              }
              if (!RegExp(r'^[A-Za-z0-9_/-]+$').hasMatch(topic)) {
                return 'Hanya huruf, angka, _ - /';
              }
              return null;
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState?.validate() ?? false) {
                Navigator.pop(dialogContext, draft.trim());
              }
            },
            child: const Text('Simpan'),
          ),
        ],
      ),
    );

    if (value == null) return;

    if (!context.mounted) return;

    final saved = await settings.setMqttTopic(value);

    if (!context.mounted) return;
    if (saved) await _applyMqtt(context, settings);
    if (!context.mounted) return;

    _showMqttResult(context, saved, 'Topik MQTT');
  }

  /// Terapkan token & topik baru ke koneksi MQTT yang sedang berjalan.
  Future<void> _applyMqtt(BuildContext context, SettingsService settings) async {
    try {
      await context.read<AbotMqttService>().updateCredentials(
            authToken: settings.mqttToken,
            topicBase: settings.mqttTopic,
          );
    } catch (_) {
      // Koneksi dicoba ulang otomatis; pesan sukses tetap ditampilkan.
    }
  }

  Future<void> _forgetAbot(BuildContext context, SettingsService settings) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Lupakan ABOT?'),
        content: const Text(
          'Token dan topik ABOT di HP ini dihapus. Untuk memakai ABOT lagi, '
          'hubungkan ulang lewat Bluetooth saat ABOT di mode SETUP.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Lupakan'),
          ),
        ],
      ),
    );
    if (confirm != true || !context.mounted) return;
    final ok = await settings.forgetAbot();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(ok ? 'ABOT dilupakan. Hubungkan lagi dari menu Perangkat ABOT.' : 'Gagal menghapus data ABOT.'),
      ),
    );
  }

  void _showMqttResult(BuildContext context, bool saved, String label) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          saved ? '$label disimpan dan langsung dipakai.' : 'Gagal menyimpan $label.',
        ),
      ),
    );
  }

  Future<void> _playFromLink(BuildContext context) async {
    final trip = context.read<TripManager>();

    final url = await showPlayLinkDialog(context);

    if (!context.mounted) return;

    if (url == null || url.isEmpty) return;

    _sendLinkCommand(
        context,
        trip,
        {
          't': 'play',
          'url': url,
        },
        'Perintah putar terkirim');
  }

  void _sendLinkCommand(
    BuildContext context,
    TripManager trip,
    Map<String, dynamic> payload,
    String okText,
  ) {
    final messenger = ScaffoldMessenger.of(context);

    try {
      trip.mqtt.publishJson(payload, requireAuthentication: true);
      messenger.showSnackBar(SnackBar(content: Text(okText)));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Gagal kirim: $e')));
    }
  }

  // ============================================================
  // AKSI BARU
  // ============================================================
  Future<void> _openPairing(BuildContext context, {required bool changeData}) async {
    await HapticService.select();
    if (!context.mounted) return;
    if (changeData) {
      final go = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          icon: const Icon(Icons.wifi_password_rounded),
          title: const Text('Ubah Wi-Fi atau API key'),
          content: const Text(
            '1. Matikan ABOT.\n'
            '2. Tahan tombol ACTION sambil menyalakan ABOT sampai hitungan 3 selesai.\n'
            '3. Lepas tombol saat layar menulis UBAH DATA, lalu tekan Lanjut.\n\n'
            'Butuh firmware 3.59.0 atau lebih baru. Tekan TALK di ABOT untuk batal.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Lanjut'),
            ),
          ],
        ),
      );
      if (go != true || !context.mounted) return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const AbotOnboardingScreen(fromSettings: true),
      ),
    );
  }

  void _openFirmware(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Pembaruan firmware')),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: const [FirmwareOtaCard()],
          ),
        ),
      ),
    );
  }

  void _push(BuildContext context, Widget page) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => page));
  }

  Future<void> _openRepo(BuildContext context) async {
    final ok = await launchUrl(Uri.parse(_repoUrl), mode: LaunchMode.externalApplication);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tidak bisa membuka GitHub')),
      );
    }
  }

  // ============================================================
  // BUILD
  // ============================================================
  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService>();
    final tts = context.watch<TtsService>();
    final scheme = Theme.of(context).colorScheme;

    final children = <Widget>[
      if (asTab)
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
          child: Text(
            'Pengaturan',
            style: TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w800,
              color: scheme.onSurface,
            ),
          ),
        ),

      // ---------------- ABOT saya ----------------
      const _GroupLabel('ABOT saya'),
      _AbotCard(
        onPair: () => _openPairing(context, changeData: false),
        onChangeData: () => _openPairing(context, changeData: true),
        onFirmware: () => _openFirmware(context),
      ),

      // ---------------- Navigasi & Suara ----------------
      const _GroupLabel('Navigasi & Suara'),
      _Group(children: [
        _SettingTile(
          icon: Icons.volume_up_rounded,
          title: 'Suara navigasi',
          subtitle: 'Instruksi belokan & tujuan',
          trailing: Switch(
            value: settings.ttsEnabled,
            onChanged: (v) async {
              await HapticService.select();
              await settings.setTtsEnabled(v);
              tts.setEnabled(settings.ttsEnabled);
            },
          ),
        ),
        _SettingTile(
          icon: Icons.record_voice_over_rounded,
          title: 'Ucapkan \u201csekarang\u201d',
          subtitle: 'Saat belokan kurang dari 50 m',
          enabled: settings.ttsEnabled,
          trailing: Switch(
            value: settings.speakNearNow,
            onChanged: settings.ttsEnabled
                ? (v) async {
                    await HapticService.select();
                    await settings.setSpeakNearNow(v);
                    tts.setSpeakNearNow(settings.speakNearNow);
                  }
                : null,
          ),
        ),
        _SettingTile(
          icon: Icons.alt_route_rounded,
          title: 'Reroute otomatis',
          subtitle: 'Hitung ulang saat keluar jalur',
          trailing: Switch(
            value: settings.autoReroute,
            onChanged: (v) async {
              await HapticService.select();
              settings.setAutoReroute(v);
            },
          ),
        ),
        _SettingTile(
          icon: Icons.layers_clear_rounded,
          title: 'Tetap jalan di latar',
          subtitle: 'Saat layar mati atau pindah app',
          trailing: Switch(
            value: settings.backgroundMode,
            onChanged: (v) async {
              await HapticService.select();
              settings.setBackgroundMode(v);
            },
          ),
        ),
      ]),

      // ---------------- Tampilan ----------------
      const _GroupLabel('Tampilan'),
      _Group(children: [
        _SettingTile(
          icon: Icons.brightness_6_rounded,
          title: 'Tema',
          value: _themeLabel(settings.theme),
          onTap: () async {
            final picked = await _pickOption<AppTheme>(
              context,
              title: 'Tema',
              current: settings.theme,
              options: const [
                _Option(AppTheme.light, 'Terang', 'Cocok untuk siang hari'),
                _Option(AppTheme.dark, 'Gelap', 'Nyaman di malam hari'),
                _Option(AppTheme.system, 'Ikuti sistem', 'Sesuai pengaturan HP'),
              ],
            );
            if (picked != null) settings.setTheme(picked);
          },
        ),
        _SettingTile(
          icon: Icons.straighten_rounded,
          title: 'Satuan jarak',
          value: settings.distanceUnit == DistanceUnit.km ? 'km' : 'mil',
          onTap: () async {
            final picked = await _pickOption<DistanceUnit>(
              context,
              title: 'Satuan jarak',
              current: settings.distanceUnit,
              options: const [
                _Option(DistanceUnit.km, 'Kilometer (km)', 'Dipakai di Indonesia'),
                _Option(DistanceUnit.miles, 'Mil (mi)', 'Satuan Inggris/Amerika'),
              ],
            );
            if (picked != null) settings.setDistanceUnit(picked);
          },
        ),
        ValueListenableBuilder<MapStyle>(
          valueListenable: MapTiles.preferred,
          builder: (context, style, _) => _SettingTile(
            icon: Icons.layers_rounded,
            title: 'Gaya peta',
            value: style == MapStyle.standard ? 'Standar' : 'HOT',
            onTap: () async {
              final picked = await _pickOption<MapStyle>(
                context,
                title: 'Gaya peta',
                current: style,
                options: [
                  _Option(MapStyle.standard, 'Standar', MapTiles.label(MapStyle.standard)),
                  const _Option(MapStyle.humanitarian, 'HOT', 'Banyak ikon tempat, dimuat lebih lambat'),
                ],
              );
              if (picked != null) await MapTiles.setPreferred(picked);
            },
          ),
        ),
        _SettingTile(
          icon: Icons.screen_lock_portrait_rounded,
          title: 'Layar tetap aktif',
          subtitle: 'Selama navigasi berjalan',
          trailing: Switch(
            value: settings.keepScreenOn,
            onChanged: (v) async {
              await HapticService.select();
              settings.setKeepScreenOn(v);
            },
          ),
        ),
      ]),

      // ---------------- Musik ----------------
      const _GroupLabel('Musik'),
      _Group(children: [
        _SettingTile(
          icon: Icons.link_rounded,
          title: 'Putar dari link',
          subtitle: 'URL langsung ke file audio',
          onTap: () async {
            await HapticService.select();
            if (!context.mounted) return;
            await _playFromLink(context);
          },
        ),
        _SettingTile(
          icon: Icons.stop_circle_outlined,
          title: 'Hentikan musik di ABOT',
          onTap: () async {
            await HapticService.select();
            if (!context.mounted) return;
            _sendLinkCommand(
                context,
                context.read<TripManager>(),
                {
                  't': 'music_stop',
                },
                'Perintah stop terkirim');
          },
          showChevron: false,
        ),
      ]),

      // ---------------- Perangkat ----------------
      const _GroupLabel('Perangkat'),
      _Group(children: [
        Builder(
          builder: (context) {
            final logs = context.watch<AbotLogService>();
            return _SettingTile(
              icon: Icons.receipt_long_rounded,
              title: 'Log perangkat',
              subtitle: logs.lines.isEmpty
                  ? 'Catatan kejadian dari ABOT'
                  : '${logs.lines.length} baris · ${logs.errorCount} error · '
                      '${logs.warningCount} peringatan',
              onTap: () => _push(context, const DeviceLogScreen()),
            );
          },
        ),
        _SettingTile(
          icon: Icons.bluetooth_searching_rounded,
          title: 'Diagnostik Bluetooth',
          subtitle: 'Uji koneksi langsung ke ABOT',
          onTap: () => _push(context, const BleDiagnosticScreen()),
        ),
        if (settings.hasMqttToken)
          _SettingTile(
            icon: Icons.link_off_rounded,
            title: 'Lupakan ABOT',
            subtitle: 'Hapus pasangan, setup ulang dari awal',
            danger: true,
            showChevron: false,
            onTap: () => _forgetAbot(context, settings),
          ),
      ]),

      // ---------------- Lanjutan (terlipat) ----------------
      const SizedBox(height: 18),
      _Group(children: [
        _ExpandableTile(
          icon: Icons.tune_rounded,
          title: 'Lanjutan',
          subtitle: 'MQTT, broker, simulator',
          children: [
            _SettingTile(
              icon: Icons.vpn_key_rounded,
              title: 'Token MQTT',
              subtitle: settings.hasMqttToken ? 'Tersimpan (${settings.mqttToken.length} karakter)' : 'Belum diatur',
              onTap: () async {
                await HapticService.select();
                if (!context.mounted) return;
                await _editMqttToken(context, settings);
              },
            ),
            _SettingTile(
              icon: Icons.tag_rounded,
              title: 'Topik MQTT',
              subtitle: settings.mqttTopic,
              onTap: () async {
                await HapticService.select();
                if (!context.mounted) return;
                await _editMqttTopic(context, settings);
              },
            ),
            _SettingTile(
              icon: Icons.cloud_rounded,
              title: 'Broker',
              subtitle: '${AbotMqttService.host}:${AbotMqttService.port} (TLS)',
              showChevron: false,
            ),
            _SettingTile(
              icon: Icons.speed_rounded,
              title: 'Kecepatan simulator',
              value: '${settings.simSpeed.toStringAsFixed(0)}x',
              onTap: () async {
                final picked = await _pickOption<double>(
                  context,
                  title: 'Kecepatan simulator',
                  current: settings.simSpeed,
                  options: [
                    for (final s in const [1, 2, 5, 10, 20, 50])
                      _Option(s.toDouble(), '${s}x', s == 1 ? 'Kecepatan normal' : '$s kali lebih cepat'),
                  ],
                );
                if (picked != null) settings.setSimSpeed(picked);
              },
            ),
          ],
        ),
      ]),

      // ---------------- Tentang ----------------
      const SizedBox(height: 12),
      _Group(children: [
        FutureBuilder<PackageInfo>(
          future: PackageInfo.fromPlatform(),
          builder: (context, snapshot) {
            final info = snapshot.data;
            final version = info == null ? '' : 'Versi ${info.version} (${info.buildNumber}) · ';
            return _SettingTile(
              icon: Icons.info_outline_rounded,
              title: 'Tentang ABOT Driver',
              subtitle: '${version}GitHub',
              onTap: () => _openRepo(context),
            );
          },
        ),
      ]),
      const SizedBox(height: 24),
    ];

    final list = ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      children: children,
    );

    if (asTab) {
      return Scaffold(body: SafeArea(bottom: false, child: list));
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Pengaturan')),
      body: list,
    );
  }
}

// ============================================================
// PILIHAN LEWAT BOTTOM SHEET
// ============================================================
class _Option<T> {
  final T value;
  final String label;
  final String? caption;

  const _Option(this.value, this.label, [this.caption]);
}

Future<T?> _pickOption<T>(
  BuildContext context, {
  required String title,
  required T current,
  required List<_Option<T>> options,
}) async {
  await HapticService.select();
  if (!context.mounted) return null;
  return showModalBottomSheet<T>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
    ),
    builder: (sheetContext) {
      final scheme = Theme.of(sheetContext).colorScheme;
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
              child: Text(
                title,
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
              ),
            ),
            for (final option in options)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Material(
                  color: option.value == current ? scheme.primaryContainer.withValues(alpha: 0.6) : Colors.transparent,
                  borderRadius: BorderRadius.circular(16),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => Navigator.pop(sheetContext, option.value),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      child: Row(
                        children: [
                          Icon(
                            option.value == current
                                ? Icons.radio_button_checked_rounded
                                : Icons.radio_button_off_rounded,
                            color: option.value == current ? scheme.primary : scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  option.label,
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                if (option.caption != null)
                                  Text(
                                    option.caption!,
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}

// ============================================================
// KARTU "ABOT SAYA"
// ============================================================
class _AbotCard extends StatelessWidget {
  final VoidCallback onPair;
  final VoidCallback onChangeData;
  final VoidCallback onFirmware;

  const _AbotCard({
    required this.onPair,
    required this.onChangeData,
    required this.onFirmware,
  });

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService>();
    final device = context.watch<AbotDeviceState>();
    final ota = context.watch<OtaService>();
    final scheme = Theme.of(context).colorScheme;
    final info = AbotStatusInfo.of(device);
    final paired = settings.hasMqttToken;

    final name = settings.abotName.isNotEmpty ? settings.abotName : 'ABOT';
    final statusParts = <String>[info.title];
    final wifi = AbotFormat.wifi(device.wifiRssi);
    if (info.ready && wifi != null) statusParts.add('Wi-Fi ${wifi.label}');

    final firmware = device.firmwareVersion ?? ota.currentVersion;
    final firmwareText =
        firmware == null ? 'Firmware belum terbaca' : 'Firmware $firmware${ota.isSimulated ? ' · simulasi' : ''}';

    return _Group(
      padding: const EdgeInsets.all(14),
      children: [
        Row(
          children: [
            AbotAvatar(device: device, size: 56),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    paired ? name : 'ABOT belum dipasangkan',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: scheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 2),
                  if (paired)
                    Row(
                      children: [
                        Container(
                          width: 9,
                          height: 9,
                          decoration: BoxDecoration(color: info.color, shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            statusParts.join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: info.color,
                            ),
                          ),
                        ),
                      ],
                    ),
                  Text(
                    paired ? firmwareText : 'Hubungkan lewat Bluetooth saat ABOT di mode SETUP',
                    style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (!paired)
          FilledButton.icon(
            onPressed: onPair,
            icon: const Icon(Icons.bluetooth_searching_rounded),
            label: const Text('Hubungkan ABOT'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(46),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
          )
        else
          Row(
            children: [
              Expanded(
                child: _CardButton(
                  icon: Icons.wifi_rounded,
                  label: 'Ubah Wi-Fi/Key',
                  onTap: onChangeData,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _CardButton(
                  icon: Icons.system_update_rounded,
                  label: 'Update firmware',
                  onTap: onFirmware,
                ),
              ),
            ],
          ),
      ],
    );
  }
}

class _CardButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _CardButton({required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.primaryContainer.withValues(alpha: 0.55),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: SizedBox(
          height: 46,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 18, color: scheme.primary),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: FontWeight.w700, color: scheme.primary),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ============================================================
// KOMPONEN DASAR
// ============================================================
Color _groupColor(BuildContext context) {
  final theme = Theme.of(context);
  return theme.brightness == Brightness.dark ? theme.colorScheme.surfaceContainerHigh : Colors.white;
}

class _GroupLabel extends StatelessWidget {
  final String text;

  const _GroupLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 20, 8, 8),
      child: Text(
        text.toUpperCase(),
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.8,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// Kartu putih membulat berisi beberapa baris, dipisah garis tipis.
class _Group extends StatelessWidget {
  final List<Widget> children;
  final EdgeInsetsGeometry? padding;

  const _Group({required this.children, this.padding});

  @override
  Widget build(BuildContext context) {
    final divider = Divider(
      height: 1,
      indent: 64,
      endIndent: 14,
      color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.5),
    );
    final items = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0 && padding == null) items.add(divider);
      items.add(children[i]);
    }
    return Container(
      padding: padding,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: _groupColor(context),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: items,
      ),
    );
  }
}

/// Satu baris pengaturan: ikon dalam lingkaran, judul, subjudul satu baris,
/// lalu kontrol di kanan (switch, nilai + panah, atau panah saja).
class _SettingTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final String? value;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool danger;
  final bool enabled;
  final bool showChevron;

  const _SettingTile({
    required this.icon,
    required this.title,
    this.subtitle,
    this.value,
    this.trailing,
    this.onTap,
    this.danger = false,
    this.enabled = true,
    this.showChevron = true,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = danger ? scheme.error : scheme.primary;
    final titleColor = danger ? scheme.error : scheme.onSurface;

    Widget? end = trailing;
    if (end == null && (value != null || (onTap != null && showChevron))) {
      end = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (value != null)
            Text(
              value!,
              style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
            ),
          if (onTap != null && showChevron) ...[
            const SizedBox(width: 4),
            Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
          ],
        ],
      );
    }

    return Opacity(
      opacity: enabled ? 1 : 0.5,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.fromLTRB(12, subtitle == null ? 10 : 9, 12, subtitle == null ? 10 : 9),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, size: 20, color: accent),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w600,
                        color: titleColor,
                      ),
                    ),
                    if (subtitle != null)
                      Text(
                        subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                      ),
                  ],
                ),
              ),
              if (end != null) ...[const SizedBox(width: 8), end],
            ],
          ),
        ),
      ),
    );
  }
}

/// Baris yang bisa dibuka-tutup (untuk bagian Lanjutan).
class _ExpandableTile extends StatefulWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final List<Widget> children;

  const _ExpandableTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.children,
  });

  @override
  State<_ExpandableTile> createState() => _ExpandableTileState();
}

class _ExpandableTileState extends State<_ExpandableTile> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SettingTile(
          icon: widget.icon,
          title: widget.title,
          subtitle: widget.subtitle,
          trailing: AnimatedRotation(
            turns: _open ? 0.5 : 0,
            duration: const Duration(milliseconds: 200),
            child: Icon(Icons.expand_more_rounded, color: scheme.onSurfaceVariant),
          ),
          onTap: () => setState(() => _open = !_open),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          child: _open
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final child in widget.children) ...[
                      Divider(
                        height: 1,
                        indent: 64,
                        endIndent: 14,
                        color: scheme.outlineVariant.withValues(alpha: 0.5),
                      ),
                      child,
                    ],
                  ],
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}
