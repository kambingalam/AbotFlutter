import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/abot_mqtt_service.dart';
import '../services/abot_setup_service.dart';
import '../services/settings_service.dart';
import '../theme/app_theme.dart';
import '../widgets/oled_preview.dart';
import 'main_shell.dart';

enum _Step { welcome, permissions, connect, code, wifi, apiKey, connecting, done }

/// Onboarding pertama kali: hubungkan HP dengan ABOT lewat Bluetooth,
/// kirim Wi-Fi & API key Groq, lalu tunggu ABOT tersambung.
/// Pasangan dengan firmware >= 3.58.0 (mode SETUP 10 langkah).
class AbotOnboardingScreen extends StatefulWidget {
  const AbotOnboardingScreen({super.key, this.fromSettings = false});

  /// true: dibuka dari Pengaturan, selesai = kembali (bukan ke beranda).
  final bool fromSettings;

  @override
  State<AbotOnboardingScreen> createState() => _AbotOnboardingScreenState();
}

class _AbotOnboardingScreenState extends State<AbotOnboardingScreen> {
  static const String _bleLostMessage = 'Bluetooth ke ABOT terputus. Pastikan Bluetooth HP menyala, lalu pilih '
      'ABOT lagi dan cocokkan kodenya. Isian Wi-Fi dan API key tidak hilang.';

  _Step _step = _Step.welcome;

  // Izin
  final Map<String, bool> _granted = {'bluetooth': false, 'location': false, 'notification': false};

  // Wi-Fi
  final _ssidController = TextEditingController();
  final _passController = TextEditingController();
  bool _showPass = false;
  bool _sendingWifi = false;
  bool _wifiRetryMode = false;

  // API key
  final _keyController = TextEditingController();
  bool _checkingKey = false;
  GroqKeyCheck? _keyResult;
  bool _keyGiven = false;

  // Menyambung
  bool _mqttSwitched = false;
  bool _serverOk = false;
  bool _serverSkipped = false;
  bool _wifiTimedOut = false;
  bool _bleLostWhileConnecting = false;
  // Naik setiap kali langkah Menyambung dimulai/ditinggalkan, supaya
  // percobaan MQTT dari sesi lama berhenti sendiri.
  int _connectGeneration = 0;
  Timer? _wifiTimer;

  String? _message;

  late final AbotSetupService _setup;

  @override
  void initState() {
    super.initState();
    _step = widget.fromSettings ? _Step.permissions : _Step.welcome;
    _setup = context.read<AbotSetupService>();
    _setup.addListener(_onSetupChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _refreshPermissions());
  }

  @override
  void dispose() {
    _wifiTimer?.cancel();
    _ssidController.dispose();
    _passController.dispose();
    _keyController.dispose();
    _setup.removeListener(_onSetupChanged);
    super.dispose();
  }

  // ============================================================
  // NAVIGASI LANGKAH
  // ============================================================
  void _go(_Step step) {
    // Wi-Fi dan API key dikirim lewat Bluetooth. Kalau koneksinya sudah putus,
    // kembali ke Hubungkan supaya ABOT bisa dipilih dan dipasangkan lagi.
    if ((step == _Step.wifi || step == _Step.apiKey) && !_setup.connected) {
      _returnToConnect(_bleLostMessage);
      return;
    }
    setState(() {
      _step = step;
      _message = null;
    });
    if (step == _Step.connect) unawaited(_setup.startScan());
    if (step == _Step.connecting) _startConnectingWatch();
  }

  /// Lepas sisa koneksi lalu kembali ke daftar ABOT. ABOT juga kembali ke
  /// layar HUBUNGKAN saat Bluetooth putus, jadi pairing diulang dari awal.
  /// Isian Wi-Fi dan API key sengaja tidak dihapus.
  void _returnToConnect(String? message) {
    _wifiRetryMode = false;
    _bleLostWhileConnecting = false;
    _connectGeneration++;
    _wifiTimer?.cancel();
    unawaited(_setup.disconnect());
    _go(_Step.connect);
    if (message != null) setState(() => _message = message);
  }

  void _back() {
    switch (_step) {
      case _Step.permissions:
        if (widget.fromSettings) {
          Navigator.of(context).pop();
        } else {
          _go(_Step.welcome);
        }
      case _Step.connect:
        _go(_Step.permissions);
      case _Step.code:
        _returnToConnect(null);
      case _Step.wifi:
        if (_wifiRetryMode) {
          // Dibuka dari layar "Wi-Fi gagal": kembali ke sana.
          _wifiRetryMode = false;
          _go(_Step.connecting);
        } else {
          // Sebelum Wi-Fi hanya ada pairing, jadi ulangi dari pilih ABOT.
          _returnToConnect(null);
        }
      case _Step.apiKey:
        _go(_Step.wifi);
      default:
        break;
    }
  }

  Future<void> _finish() async {
    await _setup.disconnect();
    if (!mounted) return;
    if (widget.fromSettings) {
      Navigator.of(context).pop(true);
    } else {
      Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const MainShell()));
    }
  }

  Future<void> _skipAll() async {
    await context.read<SettingsService>().setAbotSetupSkipped(true);
    if (!mounted) return;
    Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const MainShell()));
  }

  // ============================================================
  // REAKSI TERHADAP PESAN ABOT
  // ============================================================
  void _onSetupChanged() {
    if (!mounted) return;
    final s = _setup;
    if (_step == _Step.code) {
      if (s.rejected) {
        unawaited(s.disconnect());
        _go(_Step.connect);
        setState(() => _message = 'Pasangan dibatalkan di ABOT. Pilih ABOT lagi.');
        return;
      }
      if (s.paired && s.hasCredentials) {
        unawaited(_savePairing());
        return;
      }
    }
    // Bluetooth putus (mis. Bluetooth HP dimatikan) sebelum data selesai dikirim.
    if ((_step == _Step.code || _step == _Step.wifi || _step == _Step.apiKey) && !s.connected) {
      _returnToConnect(_bleLostMessage);
      return;
    }
    if (_step == _Step.connecting) _checkConnecting();
    setState(() {});
  }

  Future<void> _savePairing() async {
    final s = _setup;
    final ok = await context.read<SettingsService>().saveAbotPairing(
          token: s.token!,
          topic: s.topic!,
          deviceName: s.deviceName ?? 'ABOT',
        );
    if (!mounted) return;
    if (!ok) {
      setState(() => _message = 'Gagal menyimpan data pasangan di HP.');
      return;
    }
    if (_step == _Step.code) _go(_Step.wifi);
  }

  // ============================================================
  // IZIN
  // ============================================================
  Future<void> _refreshPermissions() async {
    final bt = await Permission.bluetoothScan.isGranted && await Permission.bluetoothConnect.isGranted;
    final loc = await Permission.locationWhenInUse.isGranted;
    final notif = await Permission.notification.isGranted;
    if (!mounted) return;
    setState(() {
      _granted['bluetooth'] = bt;
      _granted['location'] = loc;
      _granted['notification'] = notif;
    });
  }

  Future<void> _requestAll() async {
    await [
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.locationWhenInUse,
      Permission.notification,
    ].request();
    await _refreshPermissions();
    if (!mounted) return;
    if (_granted['bluetooth'] == true && _granted['location'] == true) {
      _go(_Step.connect);
    } else {
      setState(() => _message = 'Izin Bluetooth dan Lokasi wajib supaya HP bisa menemukan ABOT.');
    }
  }

  // ============================================================
  // HUBUNGKAN
  // ============================================================
  Future<void> _pick(ScanResult result) async {
    final ok = await _setup.connectAndRequestCode(result);
    if (!mounted) return;
    if (ok) _go(_Step.code);
  }

  // ============================================================
  // WI-FI
  // ============================================================
  Future<void> _sendWifi() async {
    final ssid = _ssidController.text.trim();
    final pass = _passController.text;
    if (ssid.isEmpty) {
      setState(() => _message = 'Isi nama Wi-Fi / hotspot dulu.');
      return;
    }
    if (pass.isNotEmpty && pass.length < 8) {
      setState(() => _message = 'Sandi Wi-Fi minimal 8 karakter.');
      return;
    }
    setState(() {
      _sendingWifi = true;
      _message = null;
    });
    try {
      await _setup.sendWifi(ssid, pass);
      final deadline = DateTime.now().add(const Duration(seconds: 6));
      while (!_setup.wifiReceived && _setup.error == null && DateTime.now().isBefore(deadline)) {
        await Future.delayed(const Duration(milliseconds: 200));
      }
      // Bluetooth putus selagi menunggu: layar sudah kembali ke Hubungkan.
      if (!mounted || _step != _Step.wifi) return;
      if (_setup.error != null) {
        setState(() => _message = _setup.error);
      } else if (!_setup.wifiReceived) {
        setState(() => _message = 'ABOT belum membalas. Pastikan Bluetooth masih tersambung.');
      } else if (_wifiRetryMode) {
        _wifiRetryMode = false;
        _go(_Step.connecting);
      } else {
        _go(_Step.apiKey);
      }
    } catch (e) {
      if (!mounted || _step != _Step.wifi) return;
      setState(() => _message = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _sendingWifi = false);
    }
  }

  // ============================================================
  // API KEY
  // ============================================================
  Future<void> _checkAndSendKey() async {
    final key = _keyController.text.trim();
    if (!key.startsWith('gsk_')) {
      setState(() => _message = 'API key Groq diawali "gsk_". Salin ulang dari console.groq.com.');
      return;
    }
    setState(() {
      _checkingKey = true;
      _message = null;
    });
    final previous = _keyResult;
    final result = await AbotSetupService.checkGroqKey(key);
    if (!mounted) return;
    setState(() {
      _keyResult = result;
      _checkingKey = false;
    });
    // Bluetooth putus selagi key dicek: layar sudah kembali ke Hubungkan.
    if (_step != _Step.apiKey) return;
    if (result == GroqKeyCheck.invalid) return;
    // Internet HP bermasalah: tekan sekali lagi untuk tetap mengirim.
    if (result == GroqKeyCheck.network && previous != GroqKeyCheck.network) return;
    try {
      await _setup.sendGroqKey(key);
      _keyGiven = true;
      _go(_Step.connecting);
    } catch (e) {
      if (!mounted || _step != _Step.apiKey) return;
      setState(() => _message = e.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _skipKey() async {
    try {
      _keyGiven = false;
      await _setup.sendGo();
      if (!mounted || _step != _Step.apiKey) return;
      _go(_Step.connecting);
    } catch (e) {
      if (!mounted || _step != _Step.apiKey) return;
      setState(() => _message = e.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _pasteKey() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isNotEmpty) setState(() => _keyController.text = text);
  }

  // ============================================================
  // MENYAMBUNG
  // ============================================================
  void _startConnectingWatch() {
    _mqttSwitched = false;
    _serverOk = false;
    _serverSkipped = false;
    _wifiTimedOut = false;
    _bleLostWhileConnecting = false;
    _connectGeneration++;
    _wifiTimer?.cancel();
    _wifiTimer = Timer(const Duration(seconds: 40), () {
      if (!mounted || _setup.wifiStatus == SetupStepStatus.ok) return;
      setState(() => _wifiTimedOut = true);
    });
    _checkConnecting();
  }

  void _checkConnecting() {
    if (_mqttSwitched) return;
    if (_setup.wifiStatus == SetupStepStatus.ok) {
      _mqttSwitched = true;
      _wifiTimer?.cancel();
      unawaited(_switchToMqtt());
    } else if (!_setup.connected) {
      // Bluetooth putus sebelum ABOT melapor Wi-Fi. ABOT tetap menyambung
      // dengan data yang sudah diterima, jadi tunggu ABOT online lewat server.
      // Tombol "Hubungkan ulang" tetap ada kalau ternyata ABOT gagal.
      _mqttSwitched = true;
      _bleLostWhileConnecting = true;
      _wifiTimer?.cancel();
      unawaited(_switchToMqtt());
    }
  }

  /// Wi-Fi ABOT sudah tersambung: lepas Bluetooth, pakai token & topik baru,
  /// lalu coba auth berulang sampai ABOT online di MQTT.
  Future<void> _switchToMqtt() async {
    final generation = _connectGeneration;
    bool stillHere() => mounted && generation == _connectGeneration && _step == _Step.connecting;
    final settings = context.read<SettingsService>();
    final mqtt = context.read<AbotMqttService>();
    await Future.delayed(const Duration(milliseconds: 800));
    await _setup.disconnect();
    try {
      await mqtt.updateCredentials(authToken: settings.mqttToken, topicBase: settings.mqttTopic);
    } catch (_) {}
    final deadline = DateTime.now().add(const Duration(seconds: 90));
    while (stillHere() && DateTime.now().isBefore(deadline)) {
      try {
        await mqtt.connectAndAuthenticate(timeout: const Duration(seconds: 10));
        if (!stillHere()) return;
        setState(() => _serverOk = true);
        await Future.delayed(const Duration(milliseconds: 1600));
        if (stillHere()) _go(_Step.done);
        return;
      } catch (_) {
        await Future.delayed(const Duration(seconds: 3));
      }
    }
    if (stillHere()) setState(() => _serverSkipped = true);
  }

  Future<void> _retryWifi() async {
    if (!_setup.connected) {
      _returnToConnect(_bleLostMessage);
      return;
    }
    try {
      setState(() => _wifiTimedOut = false);
      await _setup.sendGo();
      _startConnectingWatch();
    } catch (e) {
      setState(() => _message = e.toString().replaceFirst('Exception: ', ''));
    }
  }

  void _changeWifi() {
    _wifiRetryMode = true;
    _go(_Step.wifi);
  }

  // ============================================================
  // BUILD
  // ============================================================
  @override
  Widget build(BuildContext context) {
    context.watch<AbotSetupService>();
    if (_step == _Step.welcome) return _buildWelcome();
    if (_step == _Step.done) return _buildDone();
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: SafeArea(
          child: Column(
            children: [
              _header(),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                  child: _stepBody(),
                ),
              ),
              Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), child: _stepActions()),
            ],
          ),
        ),
      ),
    );
  }

  int get _stepNumber => switch (_step) {
        _Step.permissions => 1,
        _Step.connect => 2,
        _Step.code => 3,
        _Step.wifi => 4,
        _Step.apiKey => 5,
        _ => 6,
      };

  String get _title => switch (_step) {
        _Step.permissions => 'Izinkan akses',
        _Step.connect => 'Hubungkan ABOT',
        _Step.code => 'Cocokkan kode',
        _Step.wifi => 'Sambungkan ke Wi-Fi',
        _Step.apiKey => 'Kunci AI (Groq)',
        _ => 'Menyambungkan',
      };

  Widget _header() {
    final canBack = _step != _Step.connecting;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconButton(
                onPressed: canBack ? _back : null,
                icon: const Icon(Icons.arrow_back),
              ),
              const Spacer(),
              Text('Langkah $_stepNumber dari 6', style: const TextStyle(color: AppColors.textSecondary, fontSize: 13)),
              const Spacer(),
              const SizedBox(width: 40),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(left: 12),
            child: Row(
              children: List.generate(6, (i) {
                return Expanded(
                  child: Container(
                    height: 5,
                    margin: EdgeInsets.only(right: i == 5 ? 0 : 6),
                    decoration: BoxDecoration(
                      color: i < _stepNumber ? AppColors.primary : AppColors.divider,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                );
              }),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 18, 0, 0),
            child: Text(_title,
                style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
          ),
        ],
      ),
    );
  }

  Widget _stepBody() {
    final body = switch (_step) {
      _Step.permissions => _buildPermissions(),
      _Step.connect => _buildConnect(),
      _Step.code => _buildCode(),
      _Step.wifi => _buildWifi(),
      _Step.apiKey => _buildApiKey(),
      _ => _buildConnecting(),
    };
    final message = _message ?? (_step == _Step.connect ? _setup.error : null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        body,
        if (message != null) ...[
          const SizedBox(height: 14),
          _InfoCard(text: message, color: AppColors.destination, icon: Icons.error_outline),
        ],
        if (_step == _Step.connect && !_setup.scanning && _setup.devices.isEmpty && _setup.connectLog.isNotEmpty ||
            _step == _Step.connect && _setup.error != null && _setup.connectLog.isNotEmpty) ...[
          const SizedBox(height: 10),
          _ConnectLog(lines: _setup.connectLog),
        ],
      ],
    );
  }

  Widget _stepActions() {
    switch (_step) {
      case _Step.permissions:
        final ready = _granted['bluetooth'] == true && _granted['location'] == true;
        return _PrimaryButton(
          label: ready ? 'Lanjut' : 'Izinkan semua',
          onPressed: ready ? () => _go(_Step.connect) : _requestAll,
        );
      case _Step.connect:
        return _OutlineButton(
          label: _setup.scanning ? 'Mencari ABOT...' : 'Cari lagi',
          onPressed: _setup.scanning || _setup.connecting ? null : () => _setup.startScan(),
        );
      case _Step.code:
        return _OutlineButton(
          label: 'Kode berbeda, batalkan',
          color: AppColors.destination,
          onPressed: () {
            unawaited(_setup.disconnect());
            _go(_Step.connect);
          },
        );
      case _Step.wifi:
        return _PrimaryButton(
            label: _sendingWifi ? 'Mengirim...' : 'Lanjut', onPressed: _sendingWifi ? null : _sendWifi);
      case _Step.apiKey:
        final again = _keyResult == GroqKeyCheck.network;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _PrimaryButton(
              label: _checkingKey
                  ? 'Mengecek key...'
                  : again
                      ? 'Tetap kirim ke ABOT'
                      : 'Cek key & kirim ke ABOT',
              onPressed: _checkingKey ? null : _checkAndSendKey,
            ),
            TextButton(
                onPressed: _checkingKey ? null : _skipKey, child: const Text('Lewati, isi nanti (AI belum aktif)')),
          ],
        );
      default:
        final failed = _setup.wifiStatus == SetupStepStatus.fail || _wifiTimedOut;
        if (failed) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _PrimaryButton(label: 'Coba lagi', onPressed: _retryWifi),
              const SizedBox(height: 10),
              _OutlineButton(label: 'Ubah Wi-Fi', onPressed: _changeWifi),
            ],
          );
        }
        if (_serverSkipped) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _PrimaryButton(label: 'Lanjut ke beranda', onPressed: _finish),
              if (_bleLostWhileConnecting) ...[
                const SizedBox(height: 10),
                _OutlineButton(
                  label: 'Hubungkan ulang lewat Bluetooth',
                  onPressed: () => _returnToConnect(_bleLostMessage),
                ),
              ],
            ],
          );
        }
        if (_bleLostWhileConnecting) {
          return _OutlineButton(
            label: 'Hubungkan ulang lewat Bluetooth',
            onPressed: () => _returnToConnect(_bleLostMessage),
          );
        }
        return const SizedBox.shrink();
    }
  }

  // ------------------------------------------------------------
  Widget _buildWelcome() {
    return Scaffold(
      backgroundColor: AppColors.primary,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              const Spacer(),
              Container(
                width: 220,
                height: 220,
                decoration: const BoxDecoration(color: Color(0xFF1E88E5), shape: BoxShape.circle),
                child: const Center(child: _AbotEyes(color: Colors.white)),
              ),
              const SizedBox(height: 36),
              const Text('Halo, Pak Driver!',
                  style: TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w700)),
              const SizedBox(height: 14),
              const Text(
                'ABOT menemani perjalananmu: navigasi di layar, ngobrol pakai suara, dan musik selama di jalan.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Color(0xFFE3F2FD), fontSize: 15, height: 1.5),
              ),
              const Spacer(),
              SizedBox(
                width: double.infinity,
                height: 52,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: AppColors.primary,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  onPressed: () => _go(_Step.permissions),
                  child:
                      const Text('Mulai hubungkan ABOT', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                ),
              ),
              TextButton(
                onPressed: _skipAll,
                child: const Text('Masuk tanpa ABOT dulu', style: TextStyle(color: Color(0xFFBBDEFB))),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPermissions() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('ABOT Driver butuh izin ini supaya bisa menemukan ABOT dan memandu perjalanan.',
            style: TextStyle(color: AppColors.textSecondary, fontSize: 14, height: 1.4)),
        const SizedBox(height: 18),
        _PermissionTile(
          icon: Icons.bluetooth,
          color: AppColors.primary,
          title: 'Bluetooth',
          subtitle: 'Menemukan & menyambung ke ABOT',
          granted: _granted['bluetooth'] == true,
        ),
        _PermissionTile(
          icon: Icons.location_on_outlined,
          color: AppColors.success,
          title: 'Lokasi',
          subtitle: 'Dipakai Android untuk memindai Bluetooth dan untuk navigasi',
          granted: _granted['location'] == true,
        ),
        _PermissionTile(
          icon: Icons.notifications_none,
          color: AppColors.warning,
          title: 'Notifikasi',
          subtitle: 'Kabar baterai ABOT lemah & sampai tujuan (boleh dilewati)',
          granted: _granted['notification'] == true,
        ),
      ],
    );
  }

  Widget _buildConnect() {
    final s = _setup;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Nyalakan ABOT. Di layarnya harus tertulis HUBUNGKAN seperti ini:',
            style: TextStyle(color: AppColors.textSecondary, fontSize: 14, height: 1.4)),
        const SizedBox(height: 14),
        const Center(
          child: OledPreview(
            title: 'HUBUNGKAN',
            step: 5,
            lines: ['Buka app ABOT,', 'Hubungkan ABOT:'],
            big: 'ABOT-XXXX',
          ),
        ),
        const SizedBox(height: 10),
        const Text(
          'Belum muncul? Di ABOT tekan ACTION sampai layar HUBUNGKAN tampil.',
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            const Text('ABOT di sekitarmu',
                style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.textSecondary)),
            const Spacer(),
            if (s.scanning || s.connecting)
              const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.5)),
          ],
        ),
        const SizedBox(height: 10),
        if (s.devices.isEmpty && !s.scanning)
          const _InfoCard(
            text:
                'Belum ada ABOT ditemukan. Dekatkan HP ke ABOT, pastikan Bluetooth dan Lokasi (GPS) menyala, dan ABOT tidak sedang tersambung ke HP/aplikasi lain, lalu tekan Cari lagi.',
            color: AppColors.warning,
            icon: Icons.info_outline,
          ),
        for (final r in s.devices)
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: AppColors.primary),
            ),
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              leading: const CircleAvatar(
                backgroundColor: Color(0xFFE3F2FD),
                child: Icon(Icons.smart_toy, color: AppColors.primary),
              ),
              title: Text(AbotSetupService.nameOf(r), style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(r.rssi > -70 ? 'Sinyal kuat' : 'Sinyal lemah, dekatkan HP',
                  style: TextStyle(color: r.rssi > -70 ? AppColors.success : AppColors.warning)),
              trailing: FilledButton(
                onPressed: s.connecting ? null : () => _pick(r),
                child: Text(s.connecting ? '...' : 'Pilih'),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildCode() {
    final s = _setup;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Pastikan kode di HP sama dengan kode di layar ABOT.',
            style: TextStyle(color: AppColors.textSecondary, fontSize: 14)),
        const SizedBox(height: 16),
        _WhiteCard(
          child: Column(
            children: [
              const Text('Kode di HP', style: TextStyle(color: AppColors.textSecondary)),
              const SizedBox(height: 6),
              Text(s.pairCodeSpaced,
                  style: const TextStyle(
                      fontSize: 40, fontWeight: FontWeight.w800, color: AppColors.primaryDark, letterSpacing: 2)),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Center(
          child: OledPreview(
            title: 'CEK KODE',
            step: 6,
            lines: const ['HP: (nama HP-mu)'],
            big: s.pairCodeSpaced,
            footer: 'ACTION=YA TALK=TIDAK',
          ),
        ),
        const SizedBox(height: 16),
        const _InfoCard(
          text: 'Sama? Tekan tombol ACTION di ABOT. Halaman ini lanjut sendiri.',
          color: AppColors.success,
          icon: Icons.touch_app_outlined,
          busy: true,
        ),
      ],
    );
  }

  Widget _buildWifi() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          _wifiRetryMode
              ? 'Periksa lagi nama hotspot dan sandinya, lalu kirim ulang ke ABOT.'
              : 'ABOT butuh internet. Paling mudah pakai hotspot HP ini.',
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 14),
        ),
        const SizedBox(height: 18),
        TextField(
          controller: _ssidController,
          textInputAction: TextInputAction.next,
          decoration: const InputDecoration(
            labelText: 'Nama Wi-Fi / hotspot',
            hintText: 'contoh: Hotspot Imam',
            prefixIcon: Icon(Icons.wifi),
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _passController,
          obscureText: !_showPass,
          decoration: InputDecoration(
            labelText: 'Sandi',
            prefixIcon: const Icon(Icons.lock_outline),
            suffixIcon: IconButton(
              icon: Icon(_showPass ? Icons.visibility_off : Icons.visibility),
              onPressed: () => setState(() => _showPass = !_showPass),
            ),
          ),
        ),
        const SizedBox(height: 18),
        const _InfoCard(
          text: 'Nyalakan hotspot di pita 2,4 GHz. ABOT tidak bisa memakai Wi-Fi 5 GHz. '
              'Nama hotspot HP ini bisa dilihat di Pengaturan > Hotspot pribadi.',
          color: AppColors.primary,
          icon: Icons.lightbulb_outline,
        ),
      ],
    );
  }

  Widget _buildApiKey() {
    final result = _keyResult;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Agar ABOT bisa ngobrol, masukkan API key Groq milikmu. Gratis.',
            style: TextStyle(color: AppColors.textSecondary, fontSize: 14)),
        const SizedBox(height: 16),
        const _NumberedStep(n: 1, text: 'Buka console.groq.com, daftar / masuk'),
        const _NumberedStep(n: 2, text: 'Pilih API Keys > Create API Key'),
        const _NumberedStep(n: 3, text: 'Salin key (diawali gsk_), tempel di bawah'),
        const SizedBox(height: 8),
        _OutlineButton(
          label: 'Buka console.groq.com',
          onPressed: () => launchUrl(Uri.parse('https://console.groq.com/keys'), mode: LaunchMode.externalApplication),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _keyController,
          autocorrect: false,
          enableSuggestions: false,
          onChanged: (_) => setState(() => _keyResult = null),
          decoration: InputDecoration(
            labelText: 'API key',
            hintText: 'gsk_...',
            prefixIcon: const Icon(Icons.key_outlined),
            suffixIcon: TextButton(onPressed: _pasteKey, child: const Text('Tempel')),
          ),
        ),
        const SizedBox(height: 10),
        if (result == GroqKeyCheck.valid)
          const Text('Key valid, AI siap dipakai',
              style: TextStyle(color: AppColors.success, fontWeight: FontWeight.w700)),
        if (result == GroqKeyCheck.invalid)
          const Text('Key ditolak Groq. Salin ulang key yang benar.',
              style: TextStyle(color: AppColors.destination, fontWeight: FontWeight.w700)),
        if (result == GroqKeyCheck.network)
          const Text('Tidak bisa mengecek key (internet HP?). Tekan sekali lagi untuk tetap mengirim.',
              style: TextStyle(color: AppColors.warning, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        const Text('Key hanya dikirim ke ABOT-mu lewat Bluetooth, tidak disimpan di server mana pun.',
            style: TextStyle(color: AppColors.textSecondary, fontSize: 12)),
      ],
    );
  }

  Widget _buildConnecting() {
    final s = _setup;
    final failed = s.wifiStatus == SetupStepStatus.fail || _wifiTimedOut;
    final wifiState = failed
        ? SetupStepStatus.fail
        : (s.wifiStatus == SetupStepStatus.ok ? SetupStepStatus.ok : SetupStepStatus.running);
    final serverState = _serverOk
        ? SetupStepStatus.ok
        : _serverSkipped
            ? SetupStepStatus.skip
            : (wifiState == SetupStepStatus.ok ? SetupStepStatus.running : SetupStepStatus.waiting);
    final aiState = _serverOk ? (_keyGiven ? SetupStepStatus.ok : SetupStepStatus.skip) : SetupStepStatus.waiting;

    if (failed) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _InfoCard(
            text: 'ABOT tidak menemukan "${_ssidController.text.trim()}".\n'
                '- Pastikan hotspot HP menyala\n- Pakai 2,4 GHz, bukan 5 GHz\n- Cek lagi sandinya\n- Dekatkan HP ke ABOT',
            color: AppColors.destination,
            icon: Icons.wifi_off,
          ),
          const SizedBox(height: 16),
          const Center(
            child: OledPreview(
                title: 'WI-FI GAGAL', step: 8, lines: ['', 'Hotspot tak ketemu'], footer: 'TALK = COBA LAGI'),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('ABOT sedang menyambung. Layarnya menampilkan hal yang sama.',
            style: TextStyle(color: AppColors.textSecondary, fontSize: 14)),
        if (_bleLostWhileConnecting && !_serverOk) ...[
          const SizedBox(height: 12),
          const _InfoCard(
            text: 'Bluetooth terputus. ABOT tetap mencoba Wi-Fi dengan data yang sudah diterima, dan aplikasi '
                'menunggu ABOT online (maks. 1,5 menit). Kalau layar ABOT kembali ke HUBUNGKAN atau '
                'WI-FI GAGAL, tekan Hubungkan ulang.',
            color: AppColors.warning,
            icon: Icons.bluetooth_disabled,
          ),
        ],
        const SizedBox(height: 14),
        Center(
          child: OledPreview(
            title: 'MENYAMBUNG',
            step: 8,
            lines: ['Bluetooth', 'Wi-Fi ${_ssidController.text.trim()}', 'Server ABOT', 'Tes AI'],
          ),
        ),
        const SizedBox(height: 16),
        _WhiteCard(
          child: Column(
            children: [
              _StatusRow(
                label: _bleLostWhileConnecting ? 'Bluetooth terputus' : 'Bluetooth tersambung',
                state: _bleLostWhileConnecting ? SetupStepStatus.skip : SetupStepStatus.ok,
              ),
              const _StatusRow(label: 'Data Wi-Fi & API key terkirim', state: SetupStepStatus.ok),
              _StatusRow(label: 'ABOT tersambung ke Wi-Fi', state: wifiState),
              _StatusRow(
                label: _serverSkipped ? 'Server: ABOT belum online, coba nanti' : 'Menghubungi server ABOT',
                state: serverState,
              ),
              _StatusRow(label: _keyGiven ? 'AI Groq siap' : 'AI belum aktif (key dilewati)', state: aiState),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildDone() {
    final settings = context.watch<SettingsService>();
    final s = _setup;
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              const Spacer(),
              Container(
                width: 180,
                height: 180,
                decoration: const BoxDecoration(color: Color(0xFFE8F5E9), shape: BoxShape.circle),
                child: const Center(child: _AbotEyes(color: AppColors.success, happy: true)),
              ),
              const SizedBox(height: 24),
              const Text('ABOT siap!', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
              const SizedBox(height: 10),
              const Text('Coba tahan tombol TALK di ABOT, lalu bilang "Halo ABOT".',
                  textAlign: TextAlign.center, style: TextStyle(color: AppColors.textSecondary, fontSize: 15)),
              const SizedBox(height: 24),
              _WhiteCard(
                child: Column(
                  children: [
                    Row(
                      children: [
                        Text(settings.abotName.isEmpty ? 'ABOT' : settings.abotName,
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
                        const Spacer(),
                        const Text('Terhubung',
                            style: TextStyle(color: AppColors.success, fontWeight: FontWeight.w700)),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _KeyValue('Firmware', s.firmware ?? '-'),
                    _KeyValue('Wi-Fi', _ssidController.text.trim().isEmpty ? '-' : _ssidController.text.trim()),
                    _KeyValue('AI', _keyGiven ? 'Groq aktif' : 'Belum aktif'),
                  ],
                ),
              ),
              const Spacer(),
              SizedBox(
                width: double.infinity,
                height: 52,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.success,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  onPressed: _finish,
                  child: Text(widget.fromSettings ? 'Selesai' : 'Masuk ke Beranda',
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ==================================================================
// WIDGET KECIL
// ==================================================================
class _AbotEyes extends StatelessWidget {
  const _AbotEyes({required this.color, this.happy = false});

  final Color color;
  final bool happy;

  @override
  Widget build(BuildContext context) {
    Widget eye() => Container(
          width: 54,
          height: happy ? 34 : 52,
          decoration: BoxDecoration(
            color: color,
            borderRadius: happy
                ? const BorderRadius.vertical(top: Radius.circular(30), bottom: Radius.circular(6))
                : BorderRadius.circular(16),
          ),
        );
    return Row(mainAxisSize: MainAxisSize.min, children: [eye(), const SizedBox(width: 18), eye()]);
  }
}

class _WhiteCard extends StatelessWidget {
  const _WhiteCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.divider),
      ),
      child: child,
    );
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({required this.text, required this.color, required this.icon, this.busy = false});

  final String text;
  final Color color;
  final IconData icon;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: TextStyle(color: color, height: 1.4))),
          if (busy) ...[
            const SizedBox(width: 10),
            SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.5, color: color)),
          ],
        ],
      ),
    );
  }
}

class _PermissionTile extends StatelessWidget {
  const _PermissionTile({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.granted,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final bool granted;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: _WhiteCard(
        child: Row(
          children: [
            CircleAvatar(backgroundColor: color, child: Icon(icon, color: Colors.white)),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                  const SizedBox(height: 4),
                  Text(subtitle, style: const TextStyle(color: AppColors.textSecondary, fontSize: 12)),
                ],
              ),
            ),
            Icon(granted ? Icons.check_circle : Icons.radio_button_unchecked,
                color: granted ? AppColors.success : AppColors.divider),
          ],
        ),
      ),
    );
  }
}

class _NumberedStep extends StatelessWidget {
  const _NumberedStep({required this.n, required this.text});

  final int n;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          CircleAvatar(
            radius: 12,
            backgroundColor: AppColors.primary,
            child: Text('$n', style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
        ],
      ),
    );
  }
}

class _StatusRow extends StatelessWidget {
  const _StatusRow({required this.label, required this.state});

  final String label;
  final SetupStepStatus state;

  @override
  Widget build(BuildContext context) {
    final Widget icon = switch (state) {
      SetupStepStatus.ok => const Icon(Icons.check_circle, color: AppColors.success),
      SetupStepStatus.fail => const Icon(Icons.cancel, color: AppColors.destination),
      SetupStepStatus.skip => const Icon(Icons.remove_circle_outline, color: AppColors.warning),
      SetupStepStatus.running =>
        const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
      SetupStepStatus.waiting => const Icon(Icons.radio_button_unchecked, color: AppColors.divider),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          SizedBox(width: 26, child: Center(child: icon)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(label,
                style: TextStyle(
                  color: state == SetupStepStatus.waiting ? AppColors.textSecondary : AppColors.textPrimary,
                  fontWeight: state == SetupStepStatus.running ? FontWeight.w700 : FontWeight.w400,
                )),
          ),
        ],
      ),
    );
  }
}

class _KeyValue extends StatelessWidget {
  const _KeyValue(this.k, this.v);

  final String k;
  final String v;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Text(k, style: const TextStyle(color: AppColors.textSecondary)),
          const Spacer(),
          Text(v, style: const TextStyle(fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }
}

class _PrimaryButton extends StatelessWidget {
  const _PrimaryButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: 52,
      child: FilledButton(
        style: FilledButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
        onPressed: onPressed,
        child: Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
      ),
    );
  }
}

class _OutlineButton extends StatelessWidget {
  const _OutlineButton({required this.label, required this.onPressed, this.color = AppColors.primary});

  final String label;
  final VoidCallback? onPressed;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: 52,
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          foregroundColor: color,
          side: BorderSide(color: color, width: 2),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
        onPressed: onPressed,
        child: Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
      ),
    );
  }
}

/// Catatan teknis koneksi Bluetooth, tampil hanya saat menyambung gagal.
class _ConnectLog extends StatelessWidget {
  const _ConnectLog({required this.lines});

  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: const Text('Detail teknis (untuk laporan masalah)', style: TextStyle(fontSize: 13)),
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(8),
            ),
            child: SelectableText(
              lines.join('\n'),
              style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
            ),
          ),
        ],
      ),
    );
  }
}
