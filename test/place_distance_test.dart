import 'package:flutter_test/flutter_test.dart';
import 'package:abot_drivers/models/place.dart';
import 'package:abot_drivers/services/search_service.dart';

Place _place(double km) =>
    Place(displayName: 'Uji', lat: 0, lon: 0).withDistance(km);

void main() {
  group('Place.distanceLabel', () {
    test('di bawah 1 km ditulis meter', () {
      expect(_place(0.419).distanceLabel, '419 m');
    });

    test('di bawah 10 km satu desimal dengan koma', () {
      expect(_place(2.34).distanceLabel, '2,3 km');
    });

    test('ribuan km memakai titik pemisah', () {
      expect(_place(1415.9).distanceLabel, '1.416 km');
    });

    test('tanpa jarak = null dan tidak ikut disimpan ke riwayat', () {
      final place = Place(displayName: 'Uji', lat: 1, lon: 2);
      expect(place.distanceLabel, isNull);
      expect(_place(3).toJson().containsKey('distanceKm'), isFalse);
    });
  });

  test('SearchService.distanceKm: Medan ke RS Murni Teguh sekitar 0,4 km', () {
    final km = SearchService.distanceKm(3.5915, 98.6777, 3.5949, 98.6796);
    expect(km, closeTo(0.43, 0.05));
  });
}
