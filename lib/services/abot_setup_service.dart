import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:http/http.dart' as http;
import 'package:permission_handler/permission_handler.dart';

import '../config/app_config.dart';

/// Status satu langkah yang dilaporkan ABOT ({"t":"setup_status"}).
enum SetupStepStatus { waiting, running, ok, fail, skip }

/// Hasil pengecekan API key Groq dari HP.
enum GroqKeyCheck { valid, invalid, network }

/// Pairing & setup ABOT lewat Bluetooth (mode SETUP firmware >= 3.57.0).
///
/// Alur protokol (JSON per baris lewat Nordic UART):
///   HP  -> {"t":"pair_hello","phone":"..."}
///   ABOT-> {"t":"pair_code","code":"482913","dev":"ABOT-3F2A","fw":"3.58.0"}
///   ABOT-> {"t":"pair_ok"} + {"t":"setup_creds","token":..,"topic":..}  (setelah ACTION)
///   HP  -> {"t":"setup_wifi"} / {"t":"setup_groq"} / {"t":"setup_go"}
///   ABOT-> {"t":"setup_status","step":"data|groq|wifi|server|ai","state":".."}
class AbotSetupService extends ChangeNotifier {
  AbotSetupService() {
    _scanSubscription = FlutterBluePlus.scanResults.listen(_onScanResults);
    // startScan() di flutter_blue_plus 1.36 langsung kembali; status pindai
    // yang sebenarnya diambil dari stream isScanning.
    _isScanningSubscription = FlutterBluePlus.isScanning.listen((value) {
      if (_scanning == value) return;
      _scanning = value;
      notifyListeners();
    });
    // Bluetooth HP dimatikan di tengah setup: anggap koneksi ABOT putus saat itu
    // juga, tanpa menunggu event koneksi yang tidak selalu dikirim semua HP.
    _adapterSubscription = FlutterBluePlus.adapterState.listen(_onAdapterState);
  }

  static const Duration _codeTimeout = Duration(seconds: 12);

  final List<ScanResult> _devices = [];
  final List<int> _incoming = [];

  StreamSubscription<List<ScanResult>>? _scanSubscription;
  StreamSubscription<bool>? _isScanningSubscription;
  StreamSubscription<List<int>>? _notifySubscription;
  StreamSubscription<BluetoothConnectionState>? _connectionSubscription;
  StreamSubscription<BluetoothAdapterState>? _adapterSubscription;

  BluetoothDevice? _device;
  BluetoothCharacteristic? _rx;

  bool _scanning = false;
  bool _connecting = false;
  bool _connected = false;
  String? _error;

  String? _deviceName;
  String? _firmware;
  String? _pairCode;
  bool _paired = false;
  bool _rejected = false;
  String? _token;
  String? _topic;

  bool _wifiReceived = false;
  bool _groqReceived = false;
  SetupStepStatus _wifiStatus = SetupStepStatus.waiting;

  Completer<void>? _codeWaiter;

  List<ScanResult> get devices => List.unmodifiable(_devices);
  bool get scanning => _scanning;
  bool get connecting => _connecting;
  bool get connected => _connected;
  String? get error => _error;
  String? get deviceName => _deviceName;
  String? get firmware => _firmware;
  String? get pairCode => _pairCode;
  bool get paired => _paired;
  bool get rejected => _rejected;
  String? get token => _token;
  String? get topic => _topic;
  bool get hasCredentials => (_token ?? '').isNotEmpty && (_topic ?? '').isNotEmpty;
  bool get wifiReceived => _wifiReceived;
  bool get groqReceived => _groqReceived;
  SetupStepStatus get wifiStatus => _wifiStatus;

  /// Kode ditulis "482 913" seperti di layar ABOT.
  String get pairCodeSpaced {
    final c = _pairCode ?? '';
    if (c.length != 6) return c;
    return '${c.substring(0, 3)} ${c.substring(3)}';
  }

  // ============================================================
  // IZIN & PEMINDAIAN
  // ============================================================
  Future<bool> requestPermissions() async {
    final results = await [
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.locationWhenInUse,
    ].request();
    return results.values.every((s) => s.isGranted || s.isLimited);
  }

  Future<void> startScan() async {
    _error = null;
    try {
      if (!await FlutterBluePlus.isSupported) {
        throw Exception('HP ini tidak mendukung Bluetooth Low Energy.');
      }
      if (!await requestPermissions()) {
        throw Exception('Izin Bluetooth/lokasi belum diberikan.');
      }
      final adapter = await FlutterBluePlus.adapterState.first;
      if (adapter != BluetoothAdapterState.on) {
        if (Platform.isAndroid) {
          await FlutterBluePlus.turnOn();
        } else {
          throw Exception('Nyalakan Bluetooth HP dulu.');
        }
      }
      // Lepas koneksi ABOT yang tertinggal (mis. setelah hot restart atau
      // percobaan gagal). Selama masih tersambung, ABOT tidak beriklan
      // sehingga tidak akan muncul di hasil pindai.
      for (final device in FlutterBluePlus.connectedDevices) {
        _log('lepas koneksi lama ${device.remoteId}');
        try {
          await device.disconnect();
        } catch (_) {}
      }
      if (FlutterBluePlus.isScanningNow) {
        await FlutterBluePlus.stopScan();
      }
      _devices.clear();
      _scanning = true;
      notifyListeners();
      _log('mulai pindai 15 detik');
      await FlutterBluePlus.startScan(timeout: const Duration(seconds: 15));
    } catch (e) {
      _scanning = false;
      _error = _describeError(e);
      _log('pindai gagal: $_error');
      notifyListeners();
    }
  }

  Future<void> stopScan() async {
    try {
      await FlutterBluePlus.stopScan();
    } catch (_) {}
    _scanning = false;
    notifyListeners();
  }

  static String nameOf(ScanResult r) {
    final adv = r.advertisementData.advName;
    if (adv.isNotEmpty) return adv;
    return r.device.platformName;
  }

  void _onScanResults(List<ScanResult> results) {
    var changed = false;
    for (final r in results) {
      final byName = nameOf(r).toUpperCase().startsWith('ABOT');
      final byService =
          r.advertisementData.serviceUuids.any((g) => g.toString().toLowerCase() == AppConfig.abotServiceUuid);
      if (!byName && !byService) continue;
      final i = _devices.indexWhere((d) => d.device.remoteId == r.device.remoteId);
      if (i == -1) {
        _devices.add(r);
      } else {
        _devices[i] = r;
      }
      changed = true;
    }
    if (changed) {
      _devices.sort((a, b) => b.rssi.compareTo(a.rssi));
      notifyListeners();
    }
  }

  // ============================================================
  // HUBUNGKAN + MINTA KODE PASANGAN
  // ============================================================
  /// Sambungkan ke ABOT lalu kirim pair_hello. Kembali true bila kode
  /// pasangan sudah diterima (tampil di HP & di layar ABOT).
  Future<bool> connectAndRequestCode(ScanResult result) async {
    if (_connecting) return false;
    _resetSession();
    _connecting = true;
    _deviceName = nameOf(result);
    notifyListeners();

    final device = result.device;
    var stage = 'menyambung';
    try {
      await stopScan();

      // MTU diminta sekali saja lewat connect() (Android). Meminta MTU dua kali
      // pada satu koneksi bisa membuat stack Bluetooth ESP32 tidak menjawab.
      stage = 'menyambung';
      _log('connect ${device.remoteId}');
      await device.connect(
        timeout: const Duration(seconds: 15),
        autoConnect: false,
        mtu: Platform.isAndroid ? 247 : null,
      );
      _device = device;
      _connected = true;
      _log('tersambung, mtu=${device.mtuNow}');

      await _connectionSubscription?.cancel();
      _connectionSubscription = device.connectionState.listen((state) {
        if (state == BluetoothConnectionState.disconnected) {
          _log('koneksi putus (${device.disconnectReason?.description ?? '-'})');
          _markDisconnected('Bluetooth ABOT terputus sebelum kode pasangan diterima.');
          notifyListeners();
        }
      });

      // Beri jeda singkat: beberapa HP Android gagal discover tepat setelah connect.
      await Future<void>.delayed(const Duration(milliseconds: 400));

      stage = 'mencari layanan ABOT';
      // Jangan berlangganan Service Changed (0x2A05): ABOT tidak memakainya dan
      // penulisan CCCD tambahan itu bisa macet di ESP32.
      final services = await device.discoverServices(subscribeToServicesChanged: false);
      _log('layanan: ${services.map((s) => s.uuid.toString()).join(', ')}');
      final service = services.firstWhere(
        (s) => s.uuid.toString().toLowerCase() == AppConfig.abotServiceUuid,
        orElse: () => throw Exception('Layanan ABOT tidak ditemukan. Firmware terlalu lama?'),
      );
      BluetoothCharacteristic? rx;
      BluetoothCharacteristic? tx;
      for (final c in service.characteristics) {
        final uuid = c.uuid.toString().toLowerCase();
        if (uuid == AppConfig.abotRxCharUuid) rx = c;
        if (uuid == AppConfig.abotTxCharUuid) tx = c;
      }
      if (rx == null || tx == null) {
        throw Exception('Karakteristik Bluetooth ABOT tidak lengkap.');
      }
      _rx = rx;

      stage = 'mengaktifkan notifikasi';
      await _notifySubscription?.cancel();
      _notifySubscription = tx.onValueReceived.listen(_onNotify);
      await tx.setNotifyValue(true, timeout: 10);
      _log('notifikasi aktif');

      stage = 'meminta kode pasangan';
      _codeWaiter = Completer<void>();
      final hello = {'t': 'pair_hello', 'phone': await _phoneName()};
      await _send(hello);

      // Kirim ulang sekali bila belum ada jawaban (paket pertama bisa hilang
      // saat ABOT sedang sibuk mencoba Wi-Fi).
      final retry = Timer(const Duration(seconds: 5), () {
        final waiter = _codeWaiter;
        if (waiter != null && !waiter.isCompleted && _connected) {
          _log('belum ada balasan, kirim ulang pair_hello');
          unawaited(_send(hello).catchError((Object _) {}));
        }
      });
      try {
        await _codeWaiter!.future.timeout(
          _codeTimeout,
          onTimeout: () => throw Exception(
            'ABOT tidak membalas. Pastikan layarnya menampilkan HUBUNGKAN (mode SETUP).',
          ),
        );
      } finally {
        retry.cancel();
      }
      return true;
    } catch (e) {
      final reason = _describeError(e);
      _log('GAGAL saat $stage: $reason');
      _error = 'Gagal saat $stage: $reason';
      await disconnect();
      return false;
    } finally {
      _connecting = false;
      notifyListeners();
    }
  }

  /// Ringkas pesan error FlutterBluePlus supaya terbaca di layar.
  static String _describeError(Object e) {
    if (e is FlutterBluePlusException) {
      final desc = e.description ?? '';
      return '${e.function}: ${desc.isEmpty ? 'kode ${e.code}' : desc}';
    }
    return e.toString().replaceFirst('Exception: ', '');
  }

  /// Catatan langkah koneksi (tampil di layar Hubungkan & di konsol flutter run).
  final List<String> _connectLog = [];
  List<String> get connectLog => List.unmodifiable(_connectLog);

  void _log(String message) {
    final now = DateTime.now();
    final stamp = '${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
    _connectLog.add('$stamp $message');
    if (_connectLog.length > 30) _connectLog.removeAt(0);
    debugPrint('[SETUP-BLE] $message');
    notifyListeners();
  }

  Future<String> _phoneName() async {
    try {
      if (Platform.isAndroid) {
        final info = await DeviceInfoPlugin().androidInfo;
        final brand = info.brand.isEmpty ? '' : info.brand[0].toUpperCase() + info.brand.substring(1);
        final name = '$brand ${info.model}'.trim();
        return name.length > 17 ? name.substring(0, 17) : name;
      }
    } catch (_) {}
    return 'HP ABOT Driver';
  }

  // ============================================================
  // DATA SETUP
  // ============================================================
  Future<void> sendWifi(String ssid, String password) async {
    _wifiReceived = false;
    _wifiStatus = SetupStepStatus.waiting;
    _error = null;
    notifyListeners();
    await _send({'t': 'setup_wifi', 'ssid': ssid, 'pass': password});
  }

  Future<void> sendGroqKey(String key) async {
    _groqReceived = false;
    notifyListeners();
    await _send({'t': 'setup_groq', 'key': key});
  }

  /// Mulai menyambung (dipakai saat API key dilewati / untuk coba lagi).
  Future<void> sendGo() async {
    _wifiStatus = SetupStepStatus.running;
    _error = null;
    notifyListeners();
    await _send({'t': 'setup_go'});
  }

  // ============================================================
  // KIRIM / TERIMA
  // ============================================================
  Future<void> _send(Map<String, dynamic> payload) async {
    final rx = _rx;
    final device = _device;
    if (rx == null || device == null || !_connected) {
      throw Exception('Bluetooth ke ABOT terputus.');
    }
    final bytes = utf8.encode('${jsonEncode(payload)}\n');
    // Firmware merangkai potongan sampai ketemu '\n', jadi aman dipotong.
    final chunk = (device.mtuNow - 3).clamp(20, 240);
    for (var i = 0; i < bytes.length; i += chunk) {
      final end = (i + chunk < bytes.length) ? i + chunk : bytes.length;
      await rx.write(bytes.sublist(i, end), withoutResponse: !rx.properties.write);
    }
    _log('HP -> ABOT: ${payload['t']} (${bytes.length} byte, potongan $chunk)');
  }

  void _onNotify(List<int> value) {
    for (final byte in value) {
      if (byte == 13) continue;
      if (byte == 10) {
        if (_incoming.isNotEmpty) {
          final line = utf8.decode(_incoming, allowMalformed: true).trim();
          _incoming.clear();
          if (line.isNotEmpty) _onLine(line);
        }
        continue;
      }
      if (_incoming.length < 4096) _incoming.add(byte);
    }
  }

  void _onLine(String line) {
    Map<String, dynamic> msg;
    try {
      final decoded = jsonDecode(line);
      if (decoded is! Map) return;
      msg = Map<String, dynamic>.from(decoded);
    } catch (_) {
      return;
    }
    final type = msg['t']?.toString() ?? '';
    _log('ABOT -> HP: $type');

    switch (type) {
      case 'pair_code':
        _pairCode = msg['code']?.toString();
        _deviceName = msg['dev']?.toString() ?? _deviceName;
        _firmware = msg['fw']?.toString();
        final waiter = _codeWaiter;
        if (waiter != null && !waiter.isCompleted) waiter.complete();
        break;
      case 'pair_ok':
        _paired = true;
        break;
      case 'pair_reject':
        _rejected = true;
        _paired = false;
        break;
      case 'setup_creds':
        _token = msg['token']?.toString();
        _topic = msg['topic']?.toString();
        _deviceName = msg['dev']?.toString() ?? _deviceName;
        break;
      case 'setup_status':
        _onStatus(msg['step']?.toString() ?? '', msg['state']?.toString() ?? '');
        break;
      case 'nack':
        final why = msg['why']?.toString() ?? '';
        if (why == 'bad_wifi') _error = 'Nama atau sandi Wi-Fi tidak valid (sandi minimal 8 karakter).';
        if (why == 'bad_key') _error = 'API key harus diawali gsk_.';
        if (why == 'busy') _error = 'ABOT sedang di langkah lain. Ulangi mode SETUP.';
        break;
    }
    notifyListeners();
  }

  void _onStatus(String step, String state) {
    if (step == 'data' && state == 'wifi') _wifiReceived = true;
    if (step == 'groq' && state == 'ok') _groqReceived = true;
    if (step == 'wifi') {
      _wifiStatus = switch (state) {
        'connecting' => SetupStepStatus.running,
        'ok' => SetupStepStatus.ok,
        'fail' => SetupStepStatus.fail,
        _ => _wifiStatus,
      };
    }
  }

  // ============================================================
  // PUTUS / RESET
  // ============================================================
  void _markDisconnected(String reason) {
    _connected = false;
    _rx = null;
    final waiter = _codeWaiter;
    if (waiter != null && !waiter.isCompleted) {
      waiter.completeError(Exception(reason));
    }
  }

  void _onAdapterState(BluetoothAdapterState state) {
    if (state == BluetoothAdapterState.on || !_connected) return;
    _log('Bluetooth HP mati (${state.name})');
    _markDisconnected('Bluetooth HP dimatikan sebelum kode pasangan diterima.');
    notifyListeners();
  }

  void _resetSession() {
    _connectLog.clear();
    _error = null;
    _pairCode = null;
    _firmware = null;
    _paired = false;
    _rejected = false;
    _token = null;
    _topic = null;
    _wifiReceived = false;
    _groqReceived = false;
    _wifiStatus = SetupStepStatus.waiting;
    _incoming.clear();
  }

  Future<void> disconnect() async {
    await _notifySubscription?.cancel();
    _notifySubscription = null;
    await _connectionSubscription?.cancel();
    _connectionSubscription = null;
    final device = _device;
    _device = null;
    _rx = null;
    _connected = false;
    if (device != null) {
      try {
        await device.disconnect();
      } catch (_) {}
    }
    notifyListeners();
  }

  void clearError() {
    _error = null;
    notifyListeners();
  }

  // ============================================================
  // CEK API KEY GROQ (langsung dari HP, sebelum dikirim ke ABOT)
  // ============================================================
  static Future<GroqKeyCheck> checkGroqKey(String key) async {
    try {
      final res = await http.get(
        Uri.parse('https://api.groq.com/openai/v1/models'),
        headers: {'Authorization': 'Bearer ${key.trim()}'},
      ).timeout(const Duration(seconds: 12));
      if (res.statusCode == 200) return GroqKeyCheck.valid;
      if (res.statusCode == 401 || res.statusCode == 403) return GroqKeyCheck.invalid;
      return GroqKeyCheck.network;
    } catch (_) {
      return GroqKeyCheck.network;
    }
  }

  @override
  void dispose() {
    _scanSubscription?.cancel();
    _isScanningSubscription?.cancel();
    _notifySubscription?.cancel();
    _connectionSubscription?.cancel();
    _adapterSubscription?.cancel();
    final device = _device;
    if (device != null) {
      unawaited(device.disconnect().catchError((_) {}));
    }
    super.dispose();
  }
}
