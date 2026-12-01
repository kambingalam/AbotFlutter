import 'package:flutter_test/flutter_test.dart';

// Mengimpor main.dart memaksa `flutter test` (juga di GitHub Actions)
// meng-compile SELURUH kode aplikasi: layar, service, widget. Error Dart di
// file mana pun akan menggagalkan test ini, walau build APK gagal karena
// masalah lain.
import 'package:abot_drivers/main.dart';
import 'package:abot_drivers/services/abot_conversation_service.dart';
import 'package:abot_drivers/services/abot_log_service.dart';

void main() {
  test('seluruh aplikasi ter-compile (smoke test)', () {
    expect(AbotDriverApp, isNotNull);
    expect(rootMessengerKey, isNotNull);
  });

  group('AbotLogLine.parse (format firmware "LEVEL|pesan")', () {
    final at = DateTime(2026, 12, 1, 8, 30);

    test('INFO', () {
      final line = AbotLogLine.parse('INFO|TUJUAN TERCAPAI', at);
      expect(line.level, AbotLogLevel.info);
      expect(line.levelName, 'INFO');
      expect(line.message, 'TUJUAN TERCAPAI');
      expect(line.receivedAt, at);
    });

    test('WARN', () {
      final line = AbotLogLine.parse('WARN|AUTH GAGAL. Token salah.', at);
      expect(line.level, AbotLogLevel.warn);
      expect(line.message, 'AUTH GAGAL. Token salah.');
    });

    test('ERR dari firmware dianggap error', () {
      final line = AbotLogLine.parse('ERR|OTA gagal: heap', at);
      expect(line.level, AbotLogLevel.error);
      expect(line.levelName, 'ERR');
    });

    test('pesan boleh berisi tanda | tambahan', () {
      final line = AbotLogLine.parse('INFO|a|b', at);
      expect(line.message, 'a|b');
    });

    test('tanpa level tetap terbaca', () {
      final line = AbotLogLine.parse('teks bebas', at);
      expect(line.level, AbotLogLevel.other);
      expect(line.levelName, '-');
      expect(line.message, 'teks bebas');
    });
  });

  group('ChatEntry JSON (riwayat obrolan)', () {
    test('bolak-balik toJson/fromJson', () {
      final entry = ChatEntry(
        kind: ChatEntryKind.abot,
        text: 'Cuaca di Medan cerah.',
        time: DateTime.fromMillisecondsSinceEpoch(1796100000000),
        show: 'CERAH 31C',
      );

      final copy = ChatEntry.fromJson(entry.toJson());

      expect(copy, isNotNull);
      expect(copy!.kind, ChatEntryKind.abot);
      expect(copy.text, entry.text);
      expect(copy.time, entry.time);
      expect(copy.show, 'CERAH 31C');
    });

    test('data rusak diabaikan', () {
      expect(ChatEntry.fromJson(null), isNull);
      expect(ChatEntry.fromJson({'k': 'tidak_ada', 'x': 'a', 't': 1}), isNull);
      expect(ChatEntry.fromJson({'k': 'driver', 'x': 5, 't': 1}), isNull);
    });
  });
}
