import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../core/colombo_time.dart';
import '../core/stock_math.dart';
import '../data/db/app_database.dart';
import 'auth_service.dart';
import 'sync_queue.dart';

const _uuid = Uuid();

class ShiftService {
  final AppDatabase db;
  final SyncQueue sync;
  ShiftService(this.db, this.sync);

  Future<Shift?> currentOpen(String shopId) async {
    return (db.select(db.shifts)
          ..where((s) => s.shopId.equals(shopId) & s.closedAt.isNull())
          ..orderBy([(s) => OrderingTerm.desc(s.openedAt)])
          ..limit(1))
        .getSingleOrNull();
  }

  Future<Shift> open({
    required AuthSession session,
    required int openingFloatCents,
  }) async {
    final open = await currentOpen(session.shop.id);
    if (open != null) return open;
    final id = _uuid.v4();
    final now = ColomboTime.now();
    await db.transaction(() async {
      await db.into(db.shifts).insert(ShiftsCompanion.insert(
            id: id,
            shopId: session.shop.id,
            deviceId: session.device.id,
            openedBy: session.user.id,
            openedAt: now,
            openingFloatCents: openingFloatCents,
            businessDate: ColomboTime.businessDate(now),
          ));
      await db.into(db.cashMovements).insert(CashMovementsCompanion.insert(
            id: _uuid.v4(),
            shopId: session.shop.id,
            shiftId: id,
            type: 'opening',
            amountCents: openingFloatCents,
            operatorId: session.user.id,
            createdAt: now,
          ));
      await sync.enqueueInTransaction(
        shopId: session.shop.id,
        deviceId: session.device.id,
        eventType: 'shift_open',
        payload: {'shiftId': id, 'float': openingFloatCents},
      );
    });
    return (db.select(db.shifts)..where((s) => s.id.equals(id))).getSingle();
  }

  Future<Map<String, int>> cashSummary(String shiftId) async {
    final moves =
        await (db.select(db.cashMovements)..where((m) => m.shiftId.equals(shiftId))).get();
    var opening = 0, cashSales = 0, cashRefunds = 0, cashIn = 0, cashOut = 0, qrSales = 0;
    for (final m in moves) {
      switch (m.type) {
        case 'opening':
          opening += m.amountCents;
          break;
        case 'sale':
          cashSales += m.amountCents;
          break;
        case 'sale_qr':
          qrSales += m.amountCents;
          break;
        case 'refund':
          cashRefunds += m.amountCents;
          break;
        case 'in':
          cashIn += m.amountCents;
          break;
        case 'out':
          cashOut += m.amountCents;
          break;
      }
    }
    final expected = StockMath.expectedCashCents(
      openingFloatCents: opening,
      cashSalesCents: cashSales,
      cashRefundsCents: cashRefunds,
      cashInCents: cashIn,
      cashOutCents: cashOut,
    );
    return {
      'opening': opening,
      'cashSales': cashSales,
      'cashRefunds': cashRefunds,
      'cashIn': cashIn,
      'cashOut': cashOut,
      'qrSales': qrSales,
      'expected': expected,
    };
  }

  Future<Shift> close({
    required AuthSession session,
    required String shiftId,
    required int countedCashCents,
  }) async {
    final summary = await cashSummary(shiftId);
    final expected = summary['expected']!;
    final variance = countedCashCents - expected;
    final now = ColomboTime.now();
    await (db.update(db.shifts)..where((s) => s.id.equals(shiftId))).write(ShiftsCompanion(
      closedBy: Value(session.user.id),
      closedAt: Value(now),
      countedCashCents: Value(countedCashCents),
      expectedCashCents: Value(expected),
      cashVarianceCents: Value(variance),
    ));
    await sync.enqueueInTransaction(
      shopId: session.shop.id,
      deviceId: session.device.id,
      eventType: 'shift_close',
      payload: {
        'shiftId': shiftId,
        'counted': countedCashCents,
        'expected': expected,
        'variance': variance,
        'qrSales': summary['qrSales'],
      },
    );
    return (db.select(db.shifts)..where((s) => s.id.equals(shiftId))).getSingle();
  }

  Future<void> cashInOut({
    required AuthSession session,
    required String shiftId,
    required String type,
    required int amountCents,
    required String reason,
  }) async {
    AuthService(db).requireOwner(session);
    await db.into(db.cashMovements).insert(CashMovementsCompanion.insert(
          id: _uuid.v4(),
          shopId: session.shop.id,
          shiftId: shiftId,
          type: type,
          amountCents: amountCents,
          reason: Value(reason),
          operatorId: session.user.id,
          authorizedBy: Value(session.user.id),
          createdAt: ColomboTime.now(),
        ));
  }
}
