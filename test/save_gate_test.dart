import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:idle_game/data/save_gate.dart';
import 'package:idle_game/data/save_repository.dart';
import 'package:idle_game/domain/lantern_run.dart';
import 'package:sembast/sembast_memory.dart';

/// Flushes the async open/retry chain without waiting on the spinner forever.
Future<void> flush(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Reintentar retoma la concesión caducada con el progreso intacto',
    (tester) async {
      var now = 1000;
      final db = (await tester.runAsync(
        () => databaseFactoryMemory.openDatabase('save-gate-retry'),
      ))!;
      await tester.runAsync(() async {
        final previous = SaveRepository(
          db,
          owner: 'sesion-anterior',
          nowMs: () => now,
        );
        expect(await previous.acquire(), isTrue);
        final saved = LanternRun(
          now: () => Duration.zero,
          campaign: true,
        ).toJson();
        await previous.save({
          ...saved,
          'gold': 7,
          'victories': 3,
          'upgrades': 2,
          'sectorWins': [5, 0, 0],
          'encounter': 1,
        });
      });
      await tester.pumpWidget(
        MaterialApp(
          home: SaveGate(
            loadArt: () async {},
            database: db,
            nowMs: () => now,
            builder: (run, repository, clock, status) => Scaffold(
              body: Text(
                'oro ${run.gold} victorias ${run.victories} '
                'mejoras ${run.upgrades} encuentro ${run.encounter} '
                '${run.encounterState}',
              ),
            ),
          ),
        ),
      );
      await flush(tester);

      // La concesión de la sesión anterior sigue viva: no se entra.
      expect(find.text('Tu partida está protegida'), findsOneWidget);
      expect(find.text('Reintentar'), findsOneWidget);
      expect(find.text('Recuperar respaldo'), findsOneWidget);
      expect(find.textContaining('en otra pestaña'), findsOneWidget);
      expect(find.textContaining('Espera 30 s'), findsOneWidget);

      // Reintentar mientras la otra sesión sigue viva vuelve a comprobar.
      await tester.tap(find.text('Reintentar'));
      await flush(tester);
      expect(find.text('Tu partida está protegida'), findsOneWidget);
      expect(find.textContaining('Espera 30 s'), findsOneWidget);

      // Pasada la ventana de la concesión, el reintento entra con el progreso.
      now += 31000;
      await tester.tap(find.text('Reintentar'));
      await flush(tester);
      await tester.ensureVisible(find.text('Continuar'));
      await tester.pump();
      await tester.tap(find.text('Continuar'));
      await tester.pump();
      expect(
        find.text('oro 7 victorias 3 mejoras 2 encuentro 1 preparation'),
        findsOneWidget,
      );
      await tester.runAsync(() async {
        final store = StoreRef<String, Object?>.main();
        final current = await store.record('current').get(db);
        expect((current as Map)['gold'], 7);
        expect(await store.record('quarantine').get(db), isNull);
      });

      await tester.pumpWidget(const SizedBox());
      await flush(tester);
    },
  );

  testWidgets('Un fallo de renovación deja el mismo reintento disponible', (
    tester,
  ) async {
    var now = 1000;
    final db = (await tester.runAsync(
      () => databaseFactoryMemory.openDatabase('save-gate-renew'),
    ))!;
    await tester.pumpWidget(
      MaterialApp(
        home: SaveGate(
          loadArt: () async {},
          database: db,
          nowMs: () => now,
          builder: (run, repository, clock, status) =>
              const Scaffold(body: Text('partida en marcha')),
        ),
      ),
    );
    await flush(tester);
    expect(find.text('Continuar'), findsOneWidget);

    // La concesión caduca antes de que el heartbeat pueda renovarla.
    now += 31000;
    await tester.pump(const Duration(seconds: 5));
    await flush(tester);
    expect(find.text('Tu partida está protegida'), findsOneWidget);
    expect(find.text('Reintentar'), findsOneWidget);

    await tester.tap(find.text('Reintentar'));
    await flush(tester);
    await tester.ensureVisible(find.text('Continuar'));
    await tester.pump();
    await tester.tap(find.text('Continuar'));
    await tester.pump();
    expect(find.text('partida en marcha'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await flush(tester);
  });
}
