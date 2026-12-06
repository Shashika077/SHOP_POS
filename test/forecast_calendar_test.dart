import 'package:cools_spot/core/colombo_time.dart';
import 'package:cools_spot/data/db/app_database.dart';
import 'package:cools_spot/services/auth_service.dart';
import 'package:cools_spot/services/calendar_service.dart';
import 'package:cools_spot/services/demo_seed.dart';
import 'package:cools_spot/services/forecast_service.dart';
import 'package:cools_spot/services/sales_service.dart';
import 'package:cools_spot/services/shift_service.dart';
import 'package:cools_spot/services/sync_queue.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

void main() {
  late AppDatabase db;
  late SyncQueue sync;
  late AuthService auth;
  late AuthSession owner;
  late AuthSession cashier;
  late ForecastService forecast;
  late CalendarService calendar;
  late SalesService sales;
  late ShiftService shifts;
  late Shift shift;

  setUp(() async {
    db = AppDatabase.memory();
    sync = SyncQueue(db);
    auth = AuthService(db);
    forecast = ForecastService(db, sync);
    calendar = CalendarService(db, sync);
    sales = SalesService(db, sync);
    shifts = ShiftService(db, sync);
    await seedDemoShop(db, deviceId: 'fc-device', platform: 'windows');
    owner = await auth.signIn(pin: DemoCredentials.ownerPin);
    cashier = await auth.signIn(pin: DemoCredentials.cashierPin);
    final existing = await shifts.currentOpen(owner.shop.id);
    if (existing != null) {
      await shifts.close(
        session: owner,
        shiftId: existing.id,
        countedCashCents: existing.openingFloatCents,
      );
    }
    shift = await shifts.open(session: owner, openingFloatCents: 50000);
  });

  tearDown(() async => db.close());

  Future<void> promoteLive() async {
    await (db.update(db.shops)..where((s) => s.id.equals(owner.shop.id)))
        .write(const ShopsCompanion(mode: Value('live')));
    owner = await auth.signIn(pin: DemoCredentials.ownerPin);
    cashier = await auth.signIn(pin: DemoCredentials.cashierPin);
  }

  Future<Product> fishBun() async {
    return (db.select(db.products)..where((p) => p.sku.equals('fish_bun')))
        .getSingle();
  }

  Future<Pack> fishPack(String productId) async {
    return (db.select(db.packs)
          ..where((p) => p.productId.equals(productId) & p.isDefaultSell.equals(true)))
        .getSingle();
  }

  test('demo sales do not advance forecast progress', () async {
    // Shop stays in demo mode.
    final product = await fishBun();
    final pack = await fishPack(product.id);
    await sales.checkout(
      session: cashier,
      shiftId: shift.id,
      paymentType: 'cash',
      items: [CartItem(product: product, pack: pack, quantity: 8)],
      tenderedCents: pack.sellingPriceCents * 8,
    );
    final view = await forecast.buildView(owner);
    expect(view.tradingDays, 0);
    expect(view.nextActionEn.toLowerCase(), contains('practice'));
  });

  test('double sync of same sale does not change daily total', () async {
    await promoteLive();
    final product = await fishBun();
    final pack = await fishPack(product.id);
    final sale = await sales.checkout(
      session: cashier,
      shiftId: shift.id,
      paymentType: 'cash',
      items: [CartItem(product: product, pack: pack, quantity: 5)],
      tenderedCents: pack.sellingPriceCents * 5,
    );
    await forecast.rebuildFishBunHistory(owner);
    final first = await (db.select(db.dailyProductStats)
          ..where((r) =>
              r.shopId.equals(owner.shop.id) &
              r.productSku.equals('fish_bun') &
              r.businessDate.equals(sale.businessDate)))
        .getSingle();
    // Rebuild again as if sync replayed — total must stay unchanged.
    await forecast.rebuildFishBunHistory(owner);
    final second = await (db.select(db.dailyProductStats)
          ..where((r) =>
              r.shopId.equals(owner.shop.id) &
              r.productSku.equals('fish_bun') &
              r.businessDate.equals(sale.businessDate)))
        .getSingle();
    expect(second.unitsSold, first.unitsSold);
    expect(first.unitsSold! >= 5, isTrue);
  });

  test('demand 32 leftovers 5 suggests order 27; missing leftovers blocks order', () async {
    await promoteLive();
    final product = await fishBun();
    final pack = await fishPack(product.id);
    // Remove any demo fish-bun sales so weekday average is exactly 32.
    final prior = await (db.select(db.saleLines)
          ..where((l) => l.productId.equals(product.id)))
        .get();
    for (final line in prior) {
      await (db.delete(db.saleLines)..where((l) => l.id.equals(line.id))).go();
      await (db.delete(db.sales)..where((s) => s.id.equals(line.saleId))).go();
    }
    final target = await forecast.nextOpenBusinessDate(owner.shop.id);
    final targetWd = DateTime.parse(target).weekday;
    var cursor = DateTime.parse(target).subtract(const Duration(days: 7));
    var seeded = 0;
    // Insert historical sales so rebuildFishBunHistory keeps the 32-bun weekdays.
    while (seeded < 4) {
      if (cursor.weekday == targetWd) {
        final iso = ColomboTime.businessDate(cursor);
        if (iso.compareTo(target) < 0) {
          final saleId = const Uuid().v4();
          await db.into(db.sales).insert(SalesCompanion.insert(
                id: saleId,
                shopId: owner.shop.id,
                deviceId: owner.device.id,
                shiftId: shift.id,
                cashierId: cashier.user.id,
                billNumber: 'HIST-$seeded',
                createdAt: ColomboTime.now(),
                status: const Value('committed'),
                businessDate: iso,
                totalCents: pack.sellingPriceCents * 32,
                paymentType: 'cash',
                tenderedCents: Value(pack.sellingPriceCents * 32),
                changeCents: const Value(0),
              ));
          await db.into(db.saleLines).insert(SaleLinesCompanion.insert(
                id: const Uuid().v4(),
                saleId: saleId,
                productId: product.id,
                packId: Value(pack.id),
                nameSnapshot: product.nameSi,
                quantity: 32,
                unit: product.stockUnit,
                unitPriceCents: pack.sellingPriceCents,
                lineTotalCents: pack.sellingPriceCents * 32,
              ));
          seeded++;
        }
      }
      cursor = cursor.subtract(const Duration(days: 1));
    }

    var view = await forecast.buildView(owner);
    expect(view.predicted, 32);
    expect(view.orderSuggestion, isNull);
    expect(view.carryoverMissing, isTrue);

    await forecast.setLeftover(session: owner, leftover: 5);
    view = await forecast.buildView(owner);
    expect(view.orderSuggestion, 27);
  });

  test('saved Thursday prediction unchanged when Friday sales arrive', () async {
    await promoteLive();
    final thursday = '2025-10-23';
    await db.into(db.forecastSnapshots).insert(ForecastSnapshotsCompanion.insert(
          id: const Uuid().v4(),
          shopId: owner.shop.id,
          productSku: fishBunSku,
          targetDate: thursday,
          savedOnDate: '2025-10-22',
          weekdayEstimate: const Value(30),
          mlEstimate: const Value(28),
          createdAt: ColomboTime.now(),
        ));
    await db.into(db.dailyProductStats).insert(DailyProductStatsCompanion.insert(
          shopId: owner.shop.id,
          productSku: fishBunSku,
          businessDate: '2025-10-24',
          unitsSold: const Value(999),
          isSynthetic: const Value(false),
          dayKind: const Value('sold'),
        ));
    final snap = await (db.select(db.forecastSnapshots)
          ..where((s) =>
              s.shopId.equals(owner.shop.id) & s.targetDate.equals(thursday)))
        .getSingle();
    expect(snap.weekdayEstimate, 30);
    expect(snap.mlEstimate, 28);
    // Snapshot stays immutable — rebuild/view must not overwrite.
    await forecast.buildView(owner);
    final again = await (db.select(db.forecastSnapshots)
          ..where((s) => s.id.equals(snap.id)))
        .getSingle();
    expect(again.weekdayEstimate, 30);
    expect(again.mlEstimate, 28);
  });

  test('weekday recommended when it beats ML on comparisons', () async {
    await promoteLive();
    for (var i = 0; i < 8; i++) {
      final day = '2025-09-${(10 + i).toString().padLeft(2, '0')}';
      await db.into(db.forecastSnapshots).insert(ForecastSnapshotsCompanion.insert(
            id: const Uuid().v4(),
            shopId: owner.shop.id,
            productSku: fishBunSku,
            targetDate: day,
            savedOnDate: day,
            weekdayEstimate: const Value(30),
            mlEstimate: const Value(40),
            actualUnits: const Value(31),
            createdAt: ColomboTime.now(),
          ));
    }
    final view = await forecast.buildView(owner);
    expect(view.recommended, 'weekday_baseline');
    expect(view.comparisonDays, 8);
  });

  test('calendar: Sunday closed, Saturday staff note, Friday reminder; forecast skips Sunday; special open restores',
      () async {
    await promoteLive();
    await calendar.ensureDefaultWeeklyHours(owner.shop.id);

    // Find next Sunday / Saturday / Friday relative to today.
    var d = ColomboTime.now();
    String? sunday;
    String? saturday;
    String? friday;
    for (var i = 0; i < 14; i++) {
      final iso = ColomboTime.businessDate(d);
      if (d.weekday == DateTime.sunday && sunday == null) sunday = iso;
      if (d.weekday == DateTime.saturday && saturday == null) saturday = iso;
      if (d.weekday == DateTime.friday && friday == null) friday = iso;
      d = d.add(const Duration(days: 1));
    }
    expect(sunday, isNotNull);
    expect(saturday, isNotNull);
    expect(friday, isNotNull);

    await calendar.upsertDay(
      session: owner,
      dayDate: sunday!,
      status: 'closed',
      closureReason: 'Weekly rest',
    );
    await calendar.addNote(
      session: owner,
      dayDate: saturday!,
      body: 'School event nearby; expect more customers after 2 pm.',
      visibility: 'staff',
    );
    await calendar.addReminder(
      session: owner,
      title: 'Order fish buns',
      audience: 'both',
      repeatRule: 'weekly',
      dueDate: friday!,
      dueTime: '16:00',
      weekday: 4,
    );

    final staffSat = await calendar.scheduleFor(cashier, saturday!);
    expect(staffSat.notes, isNotEmpty);
    expect(staffSat.notes.first.body, contains('School event'));

    await calendar.addNote(
      session: owner,
      dayDate: saturday!,
      body: 'Owner private note',
      visibility: 'owner',
    );
    final staffAgain = await calendar.scheduleFor(cashier, saturday!);
    expect(staffAgain.notes.every((n) => n.visibility == 'staff'), isTrue);
    expect(staffAgain.notes.any((n) => n.body.contains('Owner private')), isFalse);

    // Complete Friday offline — next Friday remains scheduled.
    await calendar.completeReminder(
      session: cashier,
      reminderId: (await calendar.scheduleFor(owner, friday!)).reminders.first.$1.id,
      occurrenceDate: friday!,
    );
    final nextFriday = ColomboTime.businessDate(
      DateTime.parse(friday!).add(const Duration(days: 7)),
    );
    final nextSched = await calendar.scheduleFor(cashier, nextFriday);
    expect(nextSched.reminders.where((r) => !r.$2), isNotEmpty);
    final doneFriday = await calendar.scheduleFor(cashier, friday!);
    // After advance, dueDate moved — this Friday may show no pending reminder.
    expect(
      doneFriday.reminders.every((r) => r.$2) || doneFriday.reminders.isEmpty,
      isTrue,
    );

    // Forecast skips Sunday when it is tomorrow-or-next closed day.
    expect(await forecast.isShopClosedOn(owner.shop.id, sunday!), isTrue);
    final target = await forecast.nextOpenBusinessDate(
      owner.shop.id,
      from: DateTime.parse(sunday!).subtract(const Duration(days: 1)),
    );
    expect(target, isNot(equals(sunday)));

    // Special opening on that Sunday.
    await calendar.upsertDay(
      session: owner,
      dayDate: sunday!,
      status: 'open',
      openTime: '09:00',
      closeTime: '13:00',
    );
    expect(await forecast.isShopClosedOn(owner.shop.id, sunday!), isFalse);
    final openSched = await calendar.scheduleFor(owner, sunday!);
    expect(openSched.isClosed, isFalse);
    final targetAfter = await forecast.nextOpenBusinessDate(
      owner.shop.id,
      from: DateTime.parse(sunday!).subtract(const Duration(days: 1)),
    );
    expect(targetAfter, sunday);
  });
}
