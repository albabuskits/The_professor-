import 'dart:async';

import 'package:professor_database/professor_database.dart';
import 'package:professor_synchronization/professor_synchronization.dart';

/// Coordinates the outbox push loop and the incremental pull loop, applying
/// pulled rows to the local Drift mirror and committing the cursor only
/// after the mirror write succeeded.
class SyncController {
  SyncController({
    required SyncEngine engine,
    required SyncPuller puller,
    required DriftServerMirror mirror,
    this.interval = const Duration(hours: 6),
  })  : engine = engine,
        puller = puller,
        mirror = mirror,
        interval = interval;

  final SyncEngine engine;
  final SyncPuller puller;
  final DriftServerMirror mirror;
  final Duration interval;
  Timer? _timer;

  Future<void> pushPending() => engine.pushPending();

  /// Pulls the next incremental page and mirrors it into the local database.
  Future<int> pullOnce() async {
    final page = await puller.pull();
    if (page.totalRows > 0 || page.tenant != null) {
      await mirror.applyPull(page);
    }
    await puller.commitCursor(page);
    return page.totalRows;
  }

  void start() {
    _timer?.cancel();
    _timer = Timer.periodic(interval, (_) async {
      await pushPending();
      await pullOnce();
    });
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() => stop();
}
