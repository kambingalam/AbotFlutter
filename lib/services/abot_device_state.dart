import 'dart:async';

import 'package:flutter/foundation.dart';

import 'abot_mqtt_service.dart';

/// Status koneksi ABOT yang ditampilkan ke pengemudi.
enum AbotLinkStatus {
  /// Token MQTT belum diisi di Pengaturan.
  noToken,

  /// Belum tersambung ke broker MQTT.
  disconnected,

  /// Menyambung ke broker / menunggu auth_ok dari ABOT.
  connecting,

  /// ABOT menolak token (auth_fail atau timeout auth).
  authFailed,

  /// ABOT mengirim {"t":"device","online":false} (Last Will MQTT).
  offline,

  /// Sudah terautentikasi tapi tidak ada pesan dari ABOT melebihi batas.
  stale,

  /// Terautentikasi dan ABOT baru saja mengirim pesan.
  online,
}

/// Satu sumber data kondisi perangkat ABOT untuk semua layar.
///
/// Dibangun di atas [AbotMqttService] (koneksi, auth, Last Will). Isi data
/// mengikuti firmware 3.53.2:
///   hb     : ver, up, heap, minheap, psram, maxblk, rssi, rst, route, trip,
///            batt, chg, bmv, bsrc, amp
///   status : route, trip, prog, step, heap, auth, batt, chg, bmv, bsrc
///   device : online (true/false), ver
class AbotDeviceState extends ChangeNotifier {
  AbotDeviceState(this._mqtt) {
    _messageSub = _mqtt.messages.listen(_onMessage);
    _stateSub = _mqtt.states.listen((_) => _refreshStatus());

    // Detik terakhir terlihat ("3 dtk lalu") dan deteksi data basi.
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _tick());

    _refreshStatus(notify: false);
  }

  /// Sama dengan AbotMqttService.heartbeatTimeout; firmware mengirim status
  /// tiap 5 detik saat HP terhubung.
  static const Duration staleAfter = Duration(seconds: 30);

  final AbotMqttService _mqtt;

  StreamSubscription<Map<String, dynamic>>? _messageSub;
  StreamSubscription<AbotMqttState>? _stateSub;
  Timer? _ticker;
  bool _disposed = false;

  // ------------------------------------------------------------------
  // Koneksi
  // ------------------------------------------------------------------
  AbotLinkStatus _status = AbotLinkStatus.disconnected;
  AbotLinkStatus get status => _status;

  bool get isOnline => _status == AbotLinkStatus.online;

  bool _connectInProgress = false;
  bool get connectInProgress => _connectInProgress;

  String? _lastError;
  String? get lastError => _lastError;

  DateTime? _lastSeen;

  /// Waktu pesan terakhir dari ABOT (pesan apa pun di topik status).
  DateTime? get lastSeen => _lastSeen;

  DateTime? _offlineSince;

  /// Waktu ABOT mulai dianggap offline / basi (null saat online).
  DateTime? get offlineSince => _offlineSince;

  Duration? get sinceLastSeen {
    final seen = _lastSeen;
    if (seen == null) return null;
    return DateTime.now().difference(seen);
  }

  // ------------------------------------------------------------------
  // Data perangkat
  // ------------------------------------------------------------------
  String? firmwareVersion;
  int? uptimeSeconds;
  int? freeHeap;
  int? minFreeHeap;
  int? freePsram;
  int? largestBlock;
  int? wifiRssi;
  String? resetReason;
  bool? routeActive;
  bool? tripActive;
  bool? amplifierOn;

  // Baterai (firmware >= 3.53.2).
  bool batteryKnown = false;
  int? batteryPercent;
  int? batteryMilliVolts;

  /// true bila firmware membaca sensor BAT_SENSE di PCB ("bsrc":"adc").
  /// Firmware lama tanpa "bsrc" dianggap tanpa sensor.
  bool batteryHasSensor = false;
  bool batteryCharging = false;

  // ------------------------------------------------------------------
  // Aksi
  // ------------------------------------------------------------------
  /// Sambungkan ke broker dan tunggu ABOT terautentikasi.
  Future<void> connect() async {
    if (_connectInProgress) return;

    _connectInProgress = true;
    _lastError = null;
    _refreshStatus();

    try {
      await _mqtt.connectAndAuthenticate(
        timeout: const Duration(seconds: 15),
      );
    } catch (error) {
      _lastError = error is StateError ? error.message : error.toString();
      rethrow;
    } finally {
      _connectInProgress = false;
      _refreshStatus();
    }
  }

  // ------------------------------------------------------------------
  // Internal
  // ------------------------------------------------------------------
  void _onMessage(Map<String, dynamic> message) {
    final type = message['t']?.toString();

    if (type == 'device' && _asBool(message['online']) == false) {
      // Last Will: ABOT putus dari broker. Jangan dihitung "terlihat".
      _refreshStatus();
      return;
    }

    _lastSeen = DateTime.now();

    switch (type) {
      case 'hb':
        _readHeartbeat(message);
        break;

      case 'status':
        _readStatus(message);
        break;

      case 'device':
        final version = message['ver'];
        if (version != null) firmwareVersion = version.toString();
        break;
    }

    _refreshStatus(forceNotify: true);
  }

  void _readHeartbeat(Map<String, dynamic> m) {
    final version = m['ver'];
    if (version != null) firmwareVersion = version.toString();

    uptimeSeconds = _asInt(m['up']) ?? uptimeSeconds;
    freeHeap = _asInt(m['heap']) ?? freeHeap;
    minFreeHeap = _asInt(m['minheap']) ?? minFreeHeap;
    freePsram = _asInt(m['psram']) ?? freePsram;
    largestBlock = _asInt(m['maxblk']) ?? largestBlock;
    wifiRssi = _asInt(m['rssi']) ?? wifiRssi;

    final rst = m['rst'];
    if (rst != null) resetReason = rst.toString();

    routeActive = _asBool(m['route']) ?? routeActive;
    tripActive = _asBool(m['trip']) ?? tripActive;
    amplifierOn = _asBool(m['amp']) ?? amplifierOn;

    _readBattery(m);
  }

  void _readStatus(Map<String, dynamic> m) {
    freeHeap = _asInt(m['heap']) ?? freeHeap;
    routeActive = _asBool(m['route']) ?? routeActive;
    tripActive = _asBool(m['trip']) ?? tripActive;

    _readBattery(m);
  }

  void _readBattery(Map<String, dynamic> m) {
    final percent = _asInt(m['batt']);
    if (percent == null) return;

    batteryKnown = true;
    batteryPercent = percent;
    batteryMilliVolts = _asInt(m['bmv']);
    batteryHasSensor = m['bsrc']?.toString() == 'adc';
    batteryCharging = _asInt(m['chg']) == 1;
  }

  void _tick() {
    if (_disposed) return;

    // Hanya perlu menggambar ulang bila ada waktu "terakhir terlihat".
    _refreshStatus(forceNotify: _lastSeen != null);
  }

  AbotLinkStatus _computeStatus() {
    if (!_mqtt.hasAuthToken) return AbotLinkStatus.noToken;

    switch (_mqtt.state) {
      case AbotMqttState.disconnected:
        return _connectInProgress
            ? AbotLinkStatus.connecting
            : AbotLinkStatus.disconnected;

      case AbotMqttState.connecting:
      case AbotMqttState.connected:
      case AbotMqttState.authenticating:
        return AbotLinkStatus.connecting;

      case AbotMqttState.authFailed:
        return AbotLinkStatus.authFailed;

      case AbotMqttState.deviceOffline:
        return AbotLinkStatus.offline;

      case AbotMqttState.ready:
        final since = sinceLastSeen;
        if (since != null && since > staleAfter) {
          return AbotLinkStatus.stale;
        }
        return AbotLinkStatus.online;
    }
  }

  void _refreshStatus({bool notify = true, bool forceNotify = false}) {
    if (_disposed) return;

    final next = _computeStatus();
    final changed = next != _status;

    if (changed) {
      final wasUp = _status == AbotLinkStatus.online;
      final isDown =
          next == AbotLinkStatus.offline || next == AbotLinkStatus.stale;

      if (next == AbotLinkStatus.online) {
        _offlineSince = null;
      } else if (isDown && (wasUp || _offlineSince == null)) {
        _offlineSince = DateTime.now();
      }

      _status = next;
    }

    if (notify && (changed || forceNotify)) {
      notifyListeners();
    }
  }

  static int? _asInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.round();
    if (value is bool) return value ? 1 : 0;
    if (value is String) return int.tryParse(value);
    return null;
  }

  static bool? _asBool(dynamic value) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    if (value is String) {
      final lower = value.toLowerCase();
      if (lower == 'true' || lower == '1') return true;
      if (lower == 'false' || lower == '0') return false;
    }
    return null;
  }

  @override
  void dispose() {
    _disposed = true;
    _ticker?.cancel();
    _messageSub?.cancel();
    _stateSub?.cancel();
    super.dispose();
  }
}
