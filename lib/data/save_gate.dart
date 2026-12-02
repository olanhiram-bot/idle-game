import 'dart:async';

import 'package:flutter/material.dart' hide FilledButton, TextButton;
import 'package:sembast/sembast.dart';

import '../presentation/game_controls.dart';
import '../presentation/game_dialog.dart';

import 'database_native.dart' if (dart.library.js_interop) 'database_web.dart';
import 'save_repository.dart';
import 'session_owner_native.dart'
    if (dart.library.js_interop) 'session_owner_web.dart';
import '../domain/lantern_run.dart';
import '../presentation/title_screen.dart';
import '../presentation/game_badge.dart';
import '../presentation/game_theme.dart';
import '../presentation/kenney_sprites.dart';

class SaveGate extends StatefulWidget {
  const SaveGate({
    super.key,
    required this.builder,
    this.loadArt,
    this.database,
    this.nowMs,
  });
  final Widget Function(LanternRun, SaveRepository, Duration Function(), String)
  builder;

  /// Test seam: warms the art cache before opening the save.
  final Future<void> Function()? loadArt;

  /// Test seam: an already opened save database (in-memory in widget tests).
  final Database? database;

  /// Test seam: fake milliseconds clock for the lease.
  final int Function()? nowMs;
  @override
  State<SaveGate> createState() => _SaveGateState();
}

class _SaveGateState extends State<SaveGate> {
  final clock = Stopwatch()..start();
  Database? db;
  SaveRepository? repo;
  LanternRun? run;
  String? error;
  Timer? heartbeat;
  bool loading = true;
  bool entered = false;
  String status = 'Guardado local';

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _open() async {
    heartbeat?.cancel();
    try {
      await (widget.loadArt ?? KenneySprites.load)();
      final database = db ??= widget.database ?? await openSaveDatabase();
      final repository = repo ??= SaveRepository(
        database,
        owner: sessionOwner(),
        nowMs: widget.nowMs,
      );
      if (!await repository.acquire()) {
        final seconds = (await repository.leaseRemainingMs() / 1000).ceil();
        throw StateError(
          'Partida abierta en otra pestaña. '
          'Espera $seconds s y pulsa Reintentar.',
        );
      }
      final data = await repository.load();
      run = data == null
          ? LanternRun(now: () => clock.elapsed, campaign: true)
          : LanternRun.fromLegacy(data, now: () => clock.elapsed);
      if (data == null || data['campaign'] != true) {
        await repository.save(run!.toJson());
      }
      status = 'Guardado local';
      _startHeartbeat();
    } catch (e) {
      error = '$e';
    }
    if (mounted) setState(() => loading = false);
  }

  void _startHeartbeat() {
    final repository = repo;
    if (repository == null) return;
    heartbeat?.cancel();
    heartbeat = Timer.periodic(const Duration(seconds: 5), (_) async {
      try {
        await repository.renew();
      } catch (e) {
        run?.setActive(false);
        heartbeat?.cancel();
        if (mounted) {
          setState(() {
            error = '$e';
            status = 'Guardado detenido';
          });
        }
      }
    });
  }

  /// Re-runs open → acquire → load so an expired lease can be reclaimed.
  Future<void> _retry() async {
    setState(() {
      error = null;
      loading = true;
    });
    await _open();
  }

  Future<void> _recover() async {
    try {
      await repo!.restoreBackup();
      final data = await repo!.load();
      run = LanternRun.fromJson(data!, now: () => clock.elapsed);
      _startHeartbeat();
      if (mounted) setState(() => error = null);
    } catch (e) {
      if (mounted) {
        setState(
          () => error = 'No se pudo recuperar: $e. Los datos se conservan.',
        );
      }
    }
  }

  @override
  void dispose() {
    heartbeat?.cancel();
    clock.stop();
    if (repo != null) unawaited(repo!.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              GameBadge(
                icon: Icons.local_fire_department_rounded,
                color: GameStyle.gold,
                size: 64,
              ),
              SizedBox(height: 20),
              Text('Encendiendo tu aventura…'),
              SizedBox(height: 16),
              CircularProgressIndicator(),
            ],
          ),
        ),
      );
    }
    if (error != null) {
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: GameBadge(
                      icon: Icons.shield_outlined,
                      color: GameStyle.gold,
                      size: 64,
                    ),
                  ),
                  const Text(
                    'Tu partida está protegida',
                    style: TextStyle(fontSize: 22),
                  ),
                  const SizedBox(height: 16),
                  Text(error!),
                  const Text(
                    'No se borrarán datos ni se creará una partida vacía.',
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: _retry,
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('Reintentar'),
                  ),
                  if (repo != null)
                    FilledButton(
                      secondary: true,
                      onPressed: () async {
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (c) => GameDialog(
                            title: const Text('¿Restaurar la copia anterior?'),
                            content: const Text(
                              'Puede retroceder el progreso. El contenido actual se conservará en cuarentena.',
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(c, false),
                                child: const Text('Cancelar'),
                              ),
                              TextButton(
                                onPressed: () => Navigator.pop(c, true),
                                child: const Text('Restaurar'),
                              ),
                            ],
                          ),
                        );
                        if (ok == true) await _recover();
                      },
                      child: const Text('Recuperar respaldo'),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    if (!entered) {
      return TitleScreen(onContinue: () => setState(() => entered = true));
    }
    return widget.builder(run!, repo!, () => clock.elapsed, status);
  }
}
