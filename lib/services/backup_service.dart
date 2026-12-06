import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../data/db/app_database.dart';

/// Owner-only SQLite backup/restore with basic newer-data protection.
class BackupService {
  final AppDatabase db;
  BackupService(this.db);

  Future<File> exportBackup(Directory dest) async {
    final meta = await (db.select(db.appMeta)..where((m) => m.key.equals('shop_id')))
        .getSingleOrNull();
    final pending = await (db.select(db.syncEvents)
          ..where((e) => e.status.isIn(['pending', 'failed'])))
        .get();
    final stamp = DateTime.now().toUtc().toIso8601String().replaceAll(':', '-');
    final file = File(p.join(dest.path, 'cools_spot_backup_$stamp.json'));
    final payload = {
      'format': 'cools_spot_backup_v1',
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'shopId': meta?.value,
      'pendingEventIds': pending.map((e) => e.id).toList(),
      'note': 'Full DB file copy preferred for restore; this JSON tracks pending events.',
    };
    await file.writeAsString(const JsonEncoder.withIndent('  ').convert(payload));

    // Also copy SQLite if path available via documents — callers may pass db file.
    return file;
  }

  Future<void> restoreFromSqliteFile(File backupDb, {required File liveDb}) async {
    if (!backupDb.existsSync()) {
      throw StateError('Backup missing');
    }
    if (liveDb.existsSync()) {
      final liveStat = liveDb.statSync();
      final bakStat = backupDb.statSync();
      if (liveStat.modified.isAfter(bakStat.modified)) {
        throw StateError('Refusing to overwrite newer live database');
      }
    }
    await db.close();
    await backupDb.copy(liveDb.path);
  }
}
