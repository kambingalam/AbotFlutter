
import 'dart:async';
import 'dart:convert' as convert;
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:geolocator/geolocator.dart';

import '../models/abot_message.dart';
import '../models/trip.dart';
import 'abot_mqtt_service.dart';
import 'gps_service.dart';
import 'mock_ble_service.dart';
import 'osrm_service.dart';

enum TripState { idle, calculating, ready, active, arrived, error }

class TripManager extends ChangeNotifier {
  final MockBleService ble;
  final AbotMqttService mqtt;
  final GpsService gps;
  final OsrmService osrm;

  TripManager({
    required this.ble,
    required this.mqtt,
    required this.gps,
    required this.osrm,
  }) {
    _bleSub = ble.incomingStream.listen(_onBleMessage);
    _mqttSub = mqtt.messages.listen(_onMqttMessage);
    _gpsSub = gps.positionStream.listen(_onGpsUpdate);

    _connSub = ble.connectionStream.listen((connected) {
      isBleConnected = connected;
      notifyListeners();
    });

    // Mempertahankan callback background yang sudah ada.
    FlutterForegroundTask.addTaskDataCallback(_onBackgroundData);
  }

  late final StreamSubscription _bleSub;
  late final StreamSubscription<Map<String, dynamic>> _mqttSub;
  late final StreamSubscription _gpsSub;
  late final StreamSubscription _connSub;

  static const double arrivalRadiusM = 20.0;
  static const int rerouteCooldownSec = 15;
  static const Duration _mqttGpsInterval = Duration(seconds: 2);

  // ============================================================
  // STATE
  // ============================================================

  bool isBleConnected = false;

  bool get isMqttConnected => mqtt.isConnected;

  /// Minimal satu transport aktif agar perintah dapat dikirim.
  bool get isAbotConnected => isBleConnected || isMqttConnected;

  TripState state = TripState.idle;
  Trip? currentTrip;
  Position? lastPosition;
  String? errorMessage;

  /// Siapa yang pertama mendeteksi tiba di tujuan: 'abot' (pesan "arrived"
  /// dari firmware), 'hp' (GPS HP <= [arrivalRadiusM]) atau 'simulasi'.
  /// Null = belum tiba.
  String? arrivedBy;

  bool _isRerouting = false;
  bool get isRerouting => _isRerouting;

  DateTime? _lastRerouteAt;
  DateTime? _lastMqttGpsAt;

  // Rute: tunggu ack, kirim ulang kalau ESP32 restart (rute hilang).
  static const Duration _routeAckTimeout = Duration(seconds: 3);
  static const int _routeMaxAttempts = 2;
  static const Duration _routeResyncCooldown = Duration(seconds: 10);
  // Firmware membuang pesan di atas LINK_LINE_MAX (8 KB) tanpa error.
  static const int maxRoutePayloadBytes = 8000;
  static const int maxRoutePoints = 120;

  Completer<bool>? _routeAck;
  DateTime? _lastRouteSentAt;
  bool _resendingRoute = false;

  /// True jika posisi berasal dari simulator.
  bool _simulating = false;
  bool get simulating => _simulating;

  // ============================================================
  // SINKRON DENGAN LAYAR ABOT (firmware 3.53.x)
  //   {"t":"hud","i":n,"m":meter}   ABOT menampilkan langkah ke-n
  //   {"t":"passed","i":n}          ABOT menganggap langkah ke-n dilewati
  //   {"t":"step","i":n,"prog":m}   langkah aktif & progres rute ABOT
  //   {"t":"status",...,"prog":m}   progres rute ABOT tiap 5 detik
  // Indeks n merujuk ke daftar langkah yang DIKIRIM (bisa hanya langkah
  // penting bila payload > 8 KB), bukan trip.steps lengkap.
  // ============================================================
  static const Duration abotProgressMaxAge = Duration(seconds: 15);

  List<double> _deviceStepRouteDist = const <double>[];
  int? _abotHudIndex;
  DateTime? _abotHudAt;
  double? _abotProgress;
  DateTime? _abotProgressAt;
  final Set<double> _abotPassedRouteDist = <double>{};

  /// routeDistance langkah yang sedang tampil di OLED ABOT (null = tidak ada).
  double? get abotHudRouteDistance {
    final i = _abotHudIndex;
    if (i == null || i < 0 || i >= _deviceStepRouteDist.length) return null;
    return _deviceStepRouteDist[i];
  }

  DateTime? get abotHudAt => _abotHudAt;

  /// Progres rute menurut ABOT (meter). Null bila belum ada / sudah basi.
  double? get abotProgress {
    final at = _abotProgressAt;
    if (at == null || DateTime.now().difference(at) > abotProgressMaxAge) {
      return null;
    }
    return _abotProgress;
  }

  /// routeDistance langkah yang sudah dilaporkan "passed" oleh ABOT.
  Set<double> get abotPassedRouteDistances =>
      Set.unmodifiable(_abotPassedRouteDist);

  void _resetAbotSync() {
    _deviceStepRouteDist = const <double>[];
    _abotHudIndex = null;
    _abotHudAt = null;
    _abotProgress = null;
    _abotProgressAt = null;
    _abotPassedRouteDist.clear();
  }

  // ============================================================
  // GPS STATUS PROXY
  // ============================================================

  GpsStatus get gpsStatus => gps.status;
  String get gpsError => gps.lastError;

  // ============================================================
  // INIT GPS
  // ============================================================

  Future<bool> initGps() async {
    return gps.start();
  }

  // ============================================================
  // START TRIP
  // ============================================================

  Future<bool> startTrip({
    required String destinationName,
    required double toLat,
    required double toLon,
  }) async {
    state = TripState.calculating;
    errorMessage = null;
    _simulating = false;
    _lastRerouteAt = null;
    _lastMqttGpsAt = null;
    _resetAbotSync();
    arrivedBy = null;
    notifyListeners();

    debugPrint('[TRIP] === Mulai ke $destinationName ===');

    Position? pos = gps.last;
    pos ??= await gps.getOneShot();

    if (pos == null) {
      state = TripState.error;
      errorMessage = 'GPS belum dapat posisi. Coba di luar ruangan.';
      notifyListeners();
      return false;
    }

    lastPosition = pos;

    debugPrint(
      '[TRIP] GPS: ${pos.latitude}, ${pos.longitude} '
      '| acc: ${pos.accuracy.toStringAsFixed(1)}m',
    );

    final straightDist = _straightLine(
      pos.latitude,
      pos.longitude,
      toLat,
      toLon,
    );

    debugPrint(
      '[TRIP] Jarak lurus: '
      '${(straightDist / 1000).toStringAsFixed(2)} km',
    );

    if (straightDist > 200000) {
      state = TripState.error;
      errorMessage =
          'Tujuan ${(straightDist / 1000).toStringAsFixed(0)} km dari kamu. '
          'Pilih tujuan yang lebih dekat.';
      notifyListeners();
      return false;
    }

    final sw = Stopwatch()..start();
    Trip? trip;

    try {
      trip = await osrm.getRoute(
        fromLat: pos.latitude,
        fromLon: pos.longitude,
        toLat: toLat,
        toLon: toLon,
        destinationName: destinationName,
      );
    } catch (e) {
      debugPrint('[TRIP] OSRM exception: $e');
      trip = null;
    }

    sw.stop();
    debugPrint('[TRIP] OSRM ${sw.elapsedMilliseconds} ms');

    if (trip == null || !trip.isReady) {
      state = TripState.error;
      errorMessage = 'Gagal hitung rute. Coba lagi.';
      notifyListeners();
      return false;
    }

    debugPrint(
      '[TRIP] OK: ${trip.distanceKm.toStringAsFixed(2)} km, '
      '${trip.durationMin.toStringAsFixed(0)} min, '
      '${trip.steps.length} steps',
    );

    currentTrip = trip;

    if (isAbotConnected) {
      debugPrint('[TRIP] Mengirim perjalanan ke ABOT...');
      await _sendTripStart();
      unawaited(_sendRouteReliable(trip));
      debugPrint('[TRIP] Rute dikirim, ack ditunggu di latar belakang');
    } else {
      debugPrint(
        '[TRIP] BLE dan MQTT belum terhubung. '
        'Rute tetap tersedia di aplikasi.',
      );
    }

    state = TripState.ready;
    notifyListeners();
    return true;
  }

  // ============================================================
  // START TRIP DENGAN PLAN DARI PREVIEW SCREEN
  // ============================================================

  Future<bool> startTripWithPlan(Trip trip) async {
    state = TripState.calculating;
    errorMessage = null;
    _simulating = false;
    _lastRerouteAt = null;
    _lastMqttGpsAt = null;
    notifyListeners();

    debugPrint('[TRIP] === Mulai dengan rute terpilih ===');
    debugPrint('[TRIP] Destination: ${trip.destinationName}');
    debugPrint('[TRIP] Distance: ${trip.distanceKm.toStringAsFixed(2)} km');
    debugPrint('[TRIP] Duration: ${trip.durationMin.toStringAsFixed(0)} min');
    debugPrint('[TRIP] Steps: ${trip.steps.length}');

    if (!trip.isReady) {
      state = TripState.error;
      errorMessage = 'Rute tidak valid';
      notifyListeners();
      return false;
    }

    currentTrip = trip;
    lastPosition = gps.last;

    if (isAbotConnected) {
      await _sendTripStart();
      unawaited(_sendRouteReliable(trip));
    } else {
      debugPrint(
        '[TRIP] BLE dan MQTT belum terhubung. '
        'Rute hanya disimpan di aplikasi.',
      );
    }

    state = TripState.ready;
    notifyListeners();
    return true;
  }

  // ============================================================
  // START DRIVING
  // ============================================================

  Future<void> startDriving() async {
    if (currentTrip == null) return;

    state = TripState.active;
    _lastMqttGpsAt = null;

    debugPrint('[TRIP] Perjalanan aktif');
    notifyListeners();
  }

  // ============================================================
  // REROUTE
  // ============================================================

  Future<bool> reroute() async {
    if (_simulating) return false;
    if (_isRerouting) return false;
    if (state != TripState.active) return false;

    final trip = currentTrip;
    final pos = lastPosition;

    if (trip == null || pos == null) return false;

    final now = DateTime.now();

    if (_lastRerouteAt != null &&
        now.difference(_lastRerouteAt!).inSeconds <
            rerouteCooldownSec) {
      return false;
    }

    _isRerouting = true;
    _lastRerouteAt = now;
    notifyListeners();

    debugPrint('[TRIP] Reroute dari ${pos.latitude}, ${pos.longitude}');

    try {
      final newTrip = await osrm.getRoute(
        fromLat: pos.latitude,
        fromLon: pos.longitude,
        toLat: trip.destinationLat,
        toLon: trip.destinationLon,
        destinationName: trip.destinationName,
      );

      if (state != TripState.active ||
          !identical(currentTrip, trip)) {
        return false;
      }

      if (newTrip == null || !newTrip.isReady) {
        debugPrint('[TRIP] Reroute gagal');
        return false;
      }

      currentTrip = newTrip;

      if (isAbotConnected) {
        unawaited(_sendRouteReliable(newTrip));
      }

      debugPrint(
        '[TRIP] Reroute OK: '
        '${newTrip.distanceKm.toStringAsFixed(2)} km, '
        '${newTrip.steps.length} steps',
      );

      return true;
    } catch (e) {
      debugPrint('[TRIP] Reroute error: $e');
      return false;
    } finally {
      _isRerouting = false;
      notifyListeners();
    }
  }

  // ============================================================
  // STOP TRIP
  // ============================================================

  Future<void> stopTrip() async {
    state = TripState.idle;
    currentTrip = null;
    _simulating = false;
    _isRerouting = false;
    _lastRerouteAt = null;
    _lastMqttGpsAt = null;
    _resetAbotSync();

    final message = AbotMessage.tripEnd();

    if (isBleConnected) {
      try {
        await ble.send(message.toJsonString());
        debugPrint('[TRIP] trip_end terkirim lewat BLE');
      } catch (e) {
        debugPrint('[TRIP] Gagal mengirim trip_end lewat BLE: $e');
      }
    }

    await _sendMqttMessage(message);

    notifyListeners();
  }

  // ============================================================
  // BLE -> HP
  // ============================================================

  void _onBleMessage(String raw) {
    try {
      final msg = AbotMessage.fromJson(raw.trim());

      debugPrint('[ABOT BLE] ${msg.type}');

      if (msg.type == 'arrived') {
        _triggerArrival(source: 'abot');
      } else if (msg.type == 'pong') {
        debugPrint('[ABOT BLE] PONG diterima');
      }
    } catch (e) {
      debugPrint('[ABOT BLE] Parse error: $e');
    }
  }

  // ============================================================
  // MQTT -> HP
  // ============================================================

  void _onMqttMessage(Map<String, dynamic> message) {
    final type = message['t']?.toString() ?? 'unknown';

    debugPrint('[ABOT MQTT] Pesan diterima: $type');

    switch (type) {
      case 'arrived':
        _triggerArrival(source: 'abot');
        break;

      case 'pong':
        debugPrint('[ABOT MQTT] PONG diterima');
        break;

      case 'ack':
        debugPrint('[ABOT MQTT] ACK: $message');
        _completeRouteAck(true, message);
        break;

      case 'nack':
        debugPrint('[ABOT MQTT] NACK: $message');
        _completeRouteAck(false, message);
        break;

      case 'offroute':
        debugPrint('[ABOT MQTT] Peringatan keluar rute: $message');
        break;

      case 'status':
      case 'hb':
        debugPrint('[ABOT MQTT] Status ESP32: $message');
        if (type == 'status') _readAbotProgress(message['prog']);
        _resyncRouteIfNeeded(message);
        break;

      case 'hud':
        _onAbotHud(message);
        break;

      case 'passed':
        _onAbotPassed(message);
        break;

      case 'step':
        _readAbotProgress(message['prog']);
        break;

      default:
        debugPrint('[ABOT MQTT] Tipe pesan belum ditangani: $type');
    }
  }

  void _onAbotHud(Map<String, dynamic> message) {
    if (state != TripState.active) return;
    final i = _toInt(message['i']);
    if (i == null) return;
    _abotHudIndex = i;
    _abotHudAt = DateTime.now();
    notifyListeners();
  }

  void _onAbotPassed(Map<String, dynamic> message) {
    if (state != TripState.active) return;
    final i = _toInt(message['i']);
    if (i == null) return;
    if (i >= 0 && i < _deviceStepRouteDist.length) {
      _abotPassedRouteDist.add(_deviceStepRouteDist[i]);
    }
    if (_abotHudIndex == i) {
      _abotHudIndex = null;
      _abotHudAt = null;
    }
    notifyListeners();
  }

  void _readAbotProgress(Object? raw) {
    if (state != TripState.active) return;
    final prog = raw is num ? raw.toDouble() : double.tryParse('$raw');
    if (prog == null || !prog.isFinite) return;
    _abotProgress = prog;
    _abotProgressAt = DateTime.now();
    notifyListeners();
  }

  static int? _toInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.round();
    return int.tryParse('$value');
  }

  /// ack/nack boleh menyebut sasarannya (`for`), abaikan ack untuk pesan lain.
  void _completeRouteAck(bool ok, Map<String, dynamic> message) {
    final ack = _routeAck;
    if (ack == null || ack.isCompleted) return;

    final target = message['for']?.toString();
    if (target != null && target != 'route') return;

    ack.complete(ok);
  }

  /// ESP32 restart bisa menghapus rute tanpa kabar. Heartbeat membawa
  /// `route`/`trip`, jadi kirim ulang saat trip aktif tapi rute hilang.
  void _resyncRouteIfNeeded(Map<String, dynamic> message) {
    if (state != TripState.active) return;
    if (currentTrip == null) return;
    if (!isMqttConnected) return;
    if (_toBool(message['trip']) != true) return;
    if (_toBool(message['route']) != false) return;

    final last = _lastRouteSentAt;
    if (last != null &&
        DateTime.now().difference(last) < _routeResyncCooldown) {
      return;
    }

    debugPrint('[TRIP] ESP32 kehilangan rute, kirim ulang');
    unawaited(_sendRouteReliable(currentTrip!));
  }

  static bool? _toBool(Object? value) {
    if (value is bool) return value;
    if (value is num) return value != 0;

    switch (value?.toString().toLowerCase()) {
      case 'true':
      case '1':
        return true;
      case 'false':
      case '0':
        return false;
      default:
        return null;
    }
  }

  // ============================================================
  // GPS -> ABOT
  // ============================================================

  void _onGpsUpdate(Position pos) {
    if (_simulating) return;

    lastPosition = pos;
    notifyListeners();

    if (state != TripState.active) return;

    final message = AbotMessage.gpsLatLon(
      pos.latitude,
      pos.longitude,
    );

    // Jalur BLE tetap dipertahankan.
    if (isBleConnected) {
      unawaited(_sendBleMessage(message));
    }

    // MQTT dibatasi maksimal satu pengiriman setiap 2 detik.
    final now = DateTime.now();

    if (isMqttConnected &&
        (_lastMqttGpsAt == null ||
            now.difference(_lastMqttGpsAt!) >= _mqttGpsInterval)) {
      _lastMqttGpsAt = now;
      unawaited(_sendMqttMessage(message));
    }

    // Deteksi tiba di tujuan tetap menggunakan GPS aplikasi.
    final trip = currentTrip;

    if (trip != null) {
      final distance = _straightLine(
        pos.latitude,
        pos.longitude,
        trip.destinationLat,
        trip.destinationLon,
      );

      if (distance <= arrivalRadiusM) {
        _triggerArrival(source: 'hp');
      }
    }
  }

  // ============================================================
  // HELPERS
  // ============================================================

  double _straightLine(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) {
    final dx =
        (lon2 - lon1) *
        111320.0 *
        math.cos(lat1 * math.pi / 180);

    final dy = (lat2 - lat1) * 110540.0;

    return math.sqrt(dx * dx + dy * dy);
  }

  Future<void> _sendBleMessage(AbotMessage message) async {
    if (!isBleConnected) return;

    try {
      await ble.send(message.toJsonString());
      debugPrint('[ABOT BLE] Mengirim: ${message.type}');
    } catch (e) {
      debugPrint('[ABOT BLE] Gagal mengirim ${message.type}: $e');
    }
  }

  Future<void> _sendMqttMessage(AbotMessage message) async {
    if (!mqtt.isConnected) {
      debugPrint(
        '[ABOT MQTT] Belum terhubung, '
        'pesan dilewati: ${message.type}',
      );
      return;
    }

    final payload = <String, dynamic>{
      't': message.type,
      ...message.data,
    };

    try {
      // publishJson pada AbotMqttService merupakan pemanggilan sinkron.
      mqtt.publishJson(payload);
      debugPrint('[ABOT MQTT] Mengirim: ${message.type}');
    } catch (e) {
      debugPrint('[ABOT MQTT] Gagal mengirim ${message.type}: $e');
    }
  }

  Future<void> _sendTripStart() async {
    final message = AbotMessage.tripStart();

    if (isBleConnected) {
      await _sendBleMessage(message);
    }

    if (isMqttConnected) {
      await _sendMqttMessage(message);
    }

    await Future.delayed(const Duration(milliseconds: 200));
  }

  /// Kirim rute lalu tunggu ack; ulangi sekali kalau diam.
  /// Sisa kegagalan ditutup oleh resync heartbeat.
  Future<void> _sendRouteReliable(Trip trip) async {
    if (_resendingRoute) return;
    _resendingRoute = true;

    try {
      final message = _buildRouteMessage(trip);

      for (var attempt = 1; attempt <= _routeMaxAttempts; attempt++) {
        if (!isAbotConnected) return;

        final ack = _routeAck = Completer<bool>();
        _lastRouteSentAt = DateTime.now();

        if (isBleConnected) await _sendBleMessage(message);
        if (isMqttConnected) await _sendMqttMessage(message);

        final ok = await ack.future.timeout(
          _routeAckTimeout,
          onTimeout: () => false,
        );

        if (identical(_routeAck, ack)) _routeAck = null;

        if (ok) {
          debugPrint('[TRIP] Rute di-ack (percobaan $attempt)');
          return;
        }

        debugPrint('[TRIP] Rute tanpa ack (percobaan $attempt/$_routeMaxAttempts)');
      }
    } finally {
      _resendingRoute = false;
    }
  }

  /// Bungkus rute jadi pesan sekecil mungkin: langkah non-penting dibuang,
  /// titik dipangkas, angka dibulatkan, lalu titik diturunkan lagi kalau
  /// payload masih di atas 8 KB.
  AbotMessage _buildRouteMessage(Trip trip) {
    var points = maxRoutePoints;
    var importantOnly = false;

    while (true) {
      final device = trip.forDevice(maxPoints: points);
      final trimmed =
          device.steps.where((step) => step.important).toList();
      final steps = importantOnly && trimmed.isNotEmpty
          ? trimmed
          : device.steps;

      final message = AbotMessage.route(
        distance: trip.totalDistance.roundToDouble(),
        duration: trip.totalDuration.roundToDouble(),
        coords: device.coords,
        steps: steps.map((step) => step.toJson()).toList(),
      );

      final size = convert.utf8.encode(message.toJsonString()).length;

      if (size <= maxRoutePayloadBytes) {
        _rememberDeviceSteps(steps.map((s) => s.routeDistance).toList());
        return message;
      }

      if (!importantOnly) {
        importantOnly = true;
        debugPrint('[TRIP] Payload rute $size byte, buang langkah non-penting');
        continue;
      }

      if (points <= 30) {
        debugPrint(
          '[TRIP] Payload rute $size byte, masih >$maxRoutePayloadBytes '
          'walau titik sudah $points',
        );
        _rememberDeviceSteps(steps.map((s) => s.routeDistance).toList());
        return message;
      }

      points = points ~/ 2;
      debugPrint('[TRIP] Payload rute $size byte, coba $points titik');
    }
  }

  /// Simpan urutan langkah yang dikirim; indeks dari ABOT merujuk ke sini.
  /// Bila daftar berubah (reroute / rute dipangkas), status sinkron lama
  /// tidak berlaku lagi.
  void _rememberDeviceSteps(List<double> routeDistances) {
    final same = routeDistances.length == _deviceStepRouteDist.length &&
        Iterable<int>.generate(routeDistances.length).every(
          (i) => routeDistances[i] == _deviceStepRouteDist[i],
        );
    if (same) return;

    _resetAbotSync();
    _deviceStepRouteDist = List<double>.unmodifiable(routeDistances);
  }

  // ============================================================
  // BACKGROUND TASK CALLBACK
  // ============================================================

  void _onBackgroundData(Object data) {
    debugPrint('[TRIP] Background data: $data');

    if (data == 'stop_trip') {
      unawaited(stopTrip());
    }
  }

  // ============================================================
  // DISPOSE
  // ============================================================

  @override
  void dispose() {
    FlutterForegroundTask.removeTaskDataCallback(_onBackgroundData);

    _bleSub.cancel();
    _mqttSub.cancel();
    _gpsSub.cancel();
    _connSub.cancel();

    final ack = _routeAck;
    if (ack != null && !ack.isCompleted) ack.complete(false);

    super.dispose();
  }

  // ============================================================
  // SIMULATOR SUPPORT
  // ============================================================

  void setSimulatedPosition(
    Position pos,
    double distanceAlongRoute,
  ) {
    _simulating = true;
    lastPosition = pos;
    notifyListeners();

    if (state == TripState.active) {
      final message = AbotMessage.gpsLatLon(
        pos.latitude,
        pos.longitude,
      );

      if (isBleConnected) {
        unawaited(_sendBleMessage(message));
      }

      final now = DateTime.now();

      if (isMqttConnected &&
          (_lastMqttGpsAt == null ||
              now.difference(_lastMqttGpsAt!) >= _mqttGpsInterval)) {
        _lastMqttGpsAt = now;
        unawaited(_sendMqttMessage(message));
      }
    }

    final trip = currentTrip;

    if (trip != null &&
        distanceAlongRoute >= trip.totalDistance - 5 &&
        state == TripState.active) {
      _triggerArrival(source: 'simulasi');
    }
  }

  /// Dipanggil saat simulator dihentikan agar GPS asli kembali digunakan.
  void clearSimulation() {
    if (!_simulating) return;

    _simulating = false;
    notifyListeners();
  }

  void _triggerArrival({required String source}) {
    if (state == TripState.arrived) return;
    if (state != TripState.active) return;

    state = TripState.arrived;
    arrivedBy = source;
    debugPrint('[TRIP] Arrived (dideteksi oleh $source)');
    notifyListeners();
  }
}
