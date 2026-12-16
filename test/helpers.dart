import 'dart:io';

import 'package:rep_ledger_v2/data/repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Fresh in-memory database per call (seeded with the starter exercises).
Future<LedgerRepository> newTestRepo() async {
  sqfliteFfiInit();
  final db = await openLedgerDatabase(
    factory: databaseFactoryFfiNoIsolate,
    path: inMemoryDatabasePath,
  );
  return LedgerRepository(db);
}

/// A second, independent database. [newTestRepo] always returns the same
/// in-memory instance (sqflite shares one per path), so tests that move
/// data between two databases need this one.
Future<LedgerRepository> newSeparateTestRepo() async {
  sqfliteFfiInit();
  final dir = await Directory.systemTemp.createTemp('rep_ledger_test');
  final db = await openLedgerDatabase(
    factory: databaseFactoryFfiNoIsolate,
    path: '${dir.path}/ledger.db',
  );
  return _TempRepo(db, dir);
}

class _TempRepo extends LedgerRepository {
  _TempRepo(super.db, this.dir);
  final Directory dir;

  @override
  void dispose() {
    db.close().then((_) => dir.delete(recursive: true));
    super.dispose();
  }
}
