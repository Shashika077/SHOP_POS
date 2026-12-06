import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../core/colombo_time.dart';
import '../data/db/app_database.dart';

const _uuid = Uuid();

class SyncQueue {
  final AppDatabase db;
  SyncQueue(this.db);

  Future<void> enqueueInTransaction({
    required String shopId,
    required String deviceId,
    required String eventType,
    required Map<String, dynamic> payload,
  }) async {
    final meta = await (db.select(db.appMeta)..where((m) => m.key.equals('sync_seq')))
        .getSingleOrNull();
    final next = (int.tryParse(meta?.value ?? '0') ?? 0) + 1;
    await db.into(db.syncEvents).insert(SyncEventsCompanion.insert(
          id: _uuid.v4(),
          shopId: shopId,
          deviceId: deviceId,
          sequence: next,
          eventType: eventType,
          payloadJson: jsonEncode(payload),
          createdAt: ColomboTime.now(),
        ));
    if (meta == null) {
      await db.into(db.appMeta).insert(AppMetaCompanion.insert(key: 'sync_seq', value: '$next'));
    } else {
      await (db.update(db.appMeta)..where((m) => m.key.equals('sync_seq')))
          .write(AppMetaCompanion(value: Value('$next')));
    }
  }

  Future<List<SyncEvent>> pending() =>
      (db.select(db.syncEvents)
            ..where((e) => e.status.isIn(['pending', 'failed']))
            ..orderBy([(e) => OrderingTerm.asc(e.sequence)]))
          .get();

  Future<void> markAcked(List<String> ids) async {
    final now = ColomboTime.now();
    for (final id in ids) {
      await (db.update(db.syncEvents)..where((e) => e.id.equals(id))).write(
        SyncEventsCompanion(status: const Value('acked'), ackedAt: Value(now)),
      );
    }
  }

  Future<void> markFailed(String id, String error) async {
    await (db.update(db.syncEvents)..where((e) => e.id.equals(id))).write(
      SyncEventsCompanion(status: const Value('failed'), lastError: Value(error)),
    );
  }
}
