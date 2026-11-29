import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:vigoriafit/pages/places_page.dart';
import 'package:geolocator/geolocator.dart';
import 'package:vigoriafit/services/places.dart';
import 'package:vigoriafit/models/place.dart';

class FakeLocation extends GeolocatorPlatform {
  bool enabled = true;
  bool failCheck = false;
  bool failLast = false;
  bool timeout = false;
  LocationPermission permission = LocationPermission.whileInUse;
  Position? last;
  final position = Position(
    latitude: -33.4569,
    longitude: -70.6483,
    timestamp: DateTime(2026),
    accuracy: 1,
    altitude: 0,
    altitudeAccuracy: 0,
    heading: 0,
    headingAccuracy: 0,
    speed: 0,
    speedAccuracy: 0,
  );
  @override
  Future<bool> isLocationServiceEnabled() async {
    if (failCheck) throw StateError('platform unavailable');
    return enabled;
  }

  @override
  Future<LocationPermission> checkPermission() async => permission;
  @override
  Future<LocationPermission> requestPermission() async => permission;
  @override
  Future<Position> getCurrentPosition({
    LocationSettings? locationSettings,
  }) async {
    if (timeout) throw TimeoutException('GPS');
    return position;
  }

  @override
  Future<Position?> getLastKnownPosition({
    bool forceLocationManager = false,
  }) async {
    if (failLast) throw StateError('last position unavailable');
    return last;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late GeolocatorPlatform original;
  late FakeLocation fake;
  setUp(() {
    original = GeolocatorPlatform.instance;
    fake = FakeLocation();
    GeolocatorPlatform.instance = fake;
  });
  tearDown(() {
    GeolocatorPlatform.instance = original;
    Places.resetCache();
  });
  testWidgets('error de ubicación permite elegir barrio sin GPS', (tester) async {
    // Pre-populate cache so Places.search completes synchronously in widget test.
    Places.setTestCache({'gym': [], 'supplementStore': []});
    fake.failCheck = true;
    await tester.pumpWidget(const MaterialApp(home: PlacesPage()));
    await tester.pumpAndSettle();
    expect(find.text('Elegir barrio manualmente'), findsOneWidget);
    await tester.tap(find.text('Elegir barrio manualmente'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Providencia'),
      100,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('Providencia'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Buscar en este barrio'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Mostrando cerca de'), findsOneWidget);
  });
  testWidgets('reintento de ubicación vuelve a consultar GPS si no hay posición', (tester) async {
    // Pre-populate cache so Places.search completes synchronously in widget test.
    Places.setTestCache({'gym': [], 'supplementStore': []});
    fake.failCheck = true;
    await tester.pumpWidget(const MaterialApp(home: PlacesPage()));
    await tester.pumpAndSettle();
    fake.failCheck = false;
    await tester.tap(find.text('Reintentar'));
    await tester.pumpAndSettle();
    expect(find.text('Ocurrió un problema al buscar. Inténtalo de nuevo.'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  test('concedido, denegado, permanente y GPS apagado', () async {
    expect((await Places.currentPositionWithReason()).$2, LocationResult.ok);
    fake.permission = LocationPermission.denied;
    expect(
      (await Places.currentPositionWithReason()).$2,
      LocationResult.denied,
    );
    fake.permission = LocationPermission.deniedForever;
    expect(
      (await Places.currentPositionWithReason()).$2,
      LocationResult.deniedForever,
    );
    fake.enabled = false;
    expect(
      (await Places.currentPositionWithReason()).$2,
      LocationResult.serviceDisabled,
    );
  });
  test('timeout usa última posición o devuelve timeout', () async {
    fake.timeout = true;
    expect(
      (await Places.currentPositionWithReason()).$2,
      LocationResult.timeout,
    );
    fake.last = fake.position;
    expect((await Places.currentPositionWithReason()).$1, fake.position);
  });
  test('excepciones de plataforma no escapan al flujo UI', () async {
    fake.failCheck = true;
    expect((await Places.currentPositionWithReason()).$1, isNull);
    fake.failCheck = false;
    fake.timeout = true;
    fake.failLast = true;
    expect((await Places.currentPositionWithReason()).$1, isNull);
  });
  test('búsqueda offline usa assets, radio y orden ascendente', () async {
    final results = await Places.search(
      lat: -33.4569,
      lon: -70.6483,
      kind: PlaceKind.gym,
      radiusKm: 5,
    );
    expect(results, isNotEmpty);
    for (var i = 0; i < results.length; i++) {
      expect(results[i].distanceKm, inInclusiveRange(0, 5));
      if (i > 0) {
        expect(
          results[i].distanceKm,
          greaterThanOrEqualTo(results[i - 1].distanceKm),
        );
      }
    }
  });
}
