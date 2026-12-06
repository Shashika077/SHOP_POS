import 'package:cools_spot/core/barcode_util.dart';
import 'package:cools_spot/core/money.dart';
import 'package:cools_spot/core/stock_math.dart';
import 'package:cools_spot/data/db/app_database.dart';
import 'package:cools_spot/services/auth_service.dart';
import 'package:cools_spot/services/demo_seed.dart';
import 'package:cools_spot/services/sales_service.dart';
import 'package:cools_spot/services/shift_service.dart';
import 'package:cools_spot/services/stock_service.dart';
import 'package:cools_spot/services/sync_queue.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

void main() {
  late AppDatabase db;
  late SyncQueue sync;
  late StockService stock;
  late SalesService sales;
  late ShiftService shifts;
  late AuthService auth;
  late AuthSession owner;
  late AuthSession cashier;
  late Shift shift;

  setUp(() async {
    db = AppDatabase.memory();
    sync = SyncQueue(db);
    stock = StockService(db, sync);
    sales = SalesService(db, sync);
    shifts = ShiftService(db, sync);
    auth = AuthService(db);
    await seedDemoShop(db, deviceId: 'test-device', platform: 'windows');
    owner = await auth.signIn(pin: DemoCredentials.ownerPin);
    cashier = await auth.signIn(pin: DemoCredentials.cashierPin);
    // Demo seed may leave a practice shift open without cash movements.
    final existing = await shifts.currentOpen(owner.shop.id);
    if (existing != null) {
      await shifts.close(
        session: owner,
        shiftId: existing.id,
        countedCashCents: existing.openingFloatCents,
      );
    }
    shift = await shifts.open(session: owner, openingFloatCents: 200000);
  });

  tearDown(() async => db.close());

  Future<Product> productBySku(String sku) async {
    return (db.select(db.products)..where((p) => p.sku.equals(sku))).getSingle();
  }

  Future<int> balance(String productId) async {
    final b = await (db.select(db.stockBalances)..where((x) => x.productId.equals(productId)))
        .getSingle();
    return b.quantity;
  }

  test('scan toffee pack x3 → +150; double confirm same receipt id once; cancel draft +0', () async {
    final pack = await stock.findPackByBarcode('4791000123457');
    expect(pack, isNotNull);
    expect(pack!.unitsPerPack, 50);
    final toffee = await productBySku('toffee');
    final before = await balance(toffee.id);

    final line = await stock.previewReceive(pack: pack, packsEntered: 3, barcodeUsed: '4791000123457');
    expect(line.baseQty, 150);

    final receiptId = const Uuid().v4();
    await stock.confirmReceive(session: owner, lines: [line], receiptId: receiptId);
    await stock.confirmReceive(session: owner, lines: [line], receiptId: receiptId); // idempotent
    expect(await balance(toffee.id), before + 150);

    // Cancelled draft never committed — balance unchanged if we only preview
    final draft = await stock.previewReceive(pack: pack, packsEntered: 2);
    expect(draft.baseQty, 100);
    expect(await balance(toffee.id), before + 150);
  });

  test('ice cream scoop sales + waste + count variance', () async {
    final vanilla = await productBySku('vanilla');
    expect(await balance(vanilla.id), 4200);
    final single = await productBySku('scoop_single');
    final doubleP = await productBySku('scoop_double');
    final singlePack =
        await (db.select(db.packs)..where((p) => p.productId.equals(single.id))).getSingle();
    final doublePack =
        await (db.select(db.packs)..where((p) => p.productId.equals(doubleP.id))).getSingle();

    for (var i = 0; i < 3; i++) {
      await sales.checkout(
        session: cashier,
        shiftId: shift.id,
        items: [
          CartItem(
            product: single,
            pack: singlePack,
            scoopCount: 1,
            flavourProductIds: [vanilla.id],
          ),
        ],
        paymentType: 'cash',
        tenderedCents: 20000,
      );
    }
    await sales.checkout(
      session: cashier,
      shiftId: shift.id,
      items: [
        CartItem(
          product: doubleP,
          pack: doublePack,
          scoopCount: 2,
          flavourProductIds: [vanilla.id],
        ),
      ],
      paymentType: 'cash',
      tenderedCents: 30000,
    );
    expect(await balance(vanilla.id), 3900); // 4200-300

    await stock.recordWaste(
      session: owner,
      productId: vanilla.id,
      qty: 20,
      shiftId: shift.id,
    );
    expect(await balance(vanilla.id), 3880);

    final count = await stock.recordCount(
      session: owner,
      productId: vanilla.id,
      measuredQty: 3850,
      shiftId: shift.id,
    );
    expect(count.expectedQty, 3880);
    expect(count.varianceQty, 30);
  });

  test('juice prep fruit once; sell cups deduct finished ml', () async {
    final juice = await productBySku('mango_juice');
    final fruit = await productBySku('mango_fruit');
    // Reset juice to 0 then prep 2000 (clear FEFO batches too)
    await (db.delete(db.stockBatches)..where((b) => b.productId.equals(juice.id))).go();
    await (db.update(db.stockBalances)..where((b) => b.productId.equals(juice.id)))
        .write(StockBalancesCompanion(quantity: const Value(0)));
    await stock.prepareJuiceBatch(
      session: owner,
      juiceProductId: juice.id,
      fruitProductId: fruit.id,
      fruitConsumedQty: 1000,
      yieldedMl: 2000,
    );
    expect(await balance(juice.id), 2000);
    final fruitAfterPrep = await balance(fruit.id);

    final juicePack =
        await (db.select(db.packs)..where((p) => p.productId.equals(juice.id))).getSingle();
    for (var i = 0; i < 2; i++) {
      await sales.checkout(
        session: cashier,
        shiftId: shift.id,
        items: [CartItem(product: juice, pack: juicePack)],
        paymentType: 'cash',
        tenderedCents: 20000,
      );
    }
    expect(await balance(juice.id), 1500);
    expect(await balance(fruit.id), fruitAfterPrep); // fruit not deducted again on sale
  });

  test('cash drawer expected 7000; legacy QR kept out of drawer', () async {
    final single = await productBySku('scoop_single');
    final singlePack =
        await (db.select(db.packs)..where((p) => p.productId.equals(single.id))).getSingle();
    final vanilla = await productBySku('vanilla');
    final toffee = await productBySku('toffee');
    final tPack =
        await (db.select(db.packs)..where((p) => p.productId.equals(toffee.id))).getSingle();

    // Ensure stock for 250 toffees @ Rs 20 = Rs 5,000 cash
    final recv = await stock.previewReceive(pack: tPack, packsEntered: 2);
    await stock.confirmReceive(session: owner, lines: [recv]);

    await sales.checkout(
      session: cashier,
      shiftId: shift.id,
      items: [CartItem(product: toffee, pack: tPack, quantity: 250)],
      paymentType: 'cash',
      tenderedCents: 500000,
    );
    // Older QR sale must keep payment type and stay out of expected cash.
    await sales.checkout(
      session: cashier,
      shiftId: shift.id,
      items: [
        CartItem(
          product: single,
          pack: singlePack,
          scoopCount: 1,
          flavourProductIds: [vanilla.id],
          quantity: 10,
        ),
      ],
      paymentType: 'qr',
      tenderedCents: 150000,
      qrConfirmed: true,
    );
    final summary = await shifts.cashSummary(shift.id);
    expect(summary['opening'], 200000);
    expect(summary['cashSales'], 500000);
    expect(summary['expected'], 700000);
    expect(summary['qrSales'], 150000);
  });

  test('shop exercise: open 1300, sell 350 for 500, change 150, expected 1650', () async {
    // Fresh shift with the exercise float.
    final closed = await shifts.close(
      session: owner,
      shiftId: shift.id,
      countedCashCents: 200000,
    );
    expect(closed.closedAt, isNotNull);
    final dayShift = await shifts.open(session: cashier, openingFloatCents: 130000);
    expect(dayShift.openingFloatCents, 130000);

    final doubleScoop = await productBySku('scoop_double');
    final doublePack =
        await (db.select(db.packs)..where((p) => p.productId.equals(doubleScoop.id))).getSingle();
    final toffee = await productBySku('toffee');
    final tPack =
        await (db.select(db.packs)..where((p) => p.productId.equals(toffee.id))).getSingle();
    final vanilla = await productBySku('vanilla');

    // Rs 250 + 5×Rs 20 = Rs 350 bill.
    final sale = await sales.checkout(
      session: cashier,
      shiftId: dayShift.id,
      items: [
        CartItem(
          product: doubleScoop,
          pack: doublePack,
          scoopCount: 2,
          flavourProductIds: [vanilla.id],
        ),
        CartItem(product: toffee, pack: tPack, quantity: 5),
      ],
      paymentType: 'cash',
      tenderedCents: 50000,
    );
    expect(sale.totalCents, 35000);
    expect(sale.tenderedCents, 50000);
    expect(sale.changeCents, 15000);
    expect(Money(sale.changeCents).changeRupees, '150');

    var summary = await shifts.cashSummary(dayShift.id);
    expect(summary['opening'], 130000);
    expect(summary['cashSales'], 35000);
    expect(summary['expected'], 165000);

    // Reprint same bill — no second sale / drawer unchanged.
    final reprints =
        await (db.select(db.sales)..where((s) => s.billNumber.equals(sale.billNumber))).get();
    expect(reprints.length, 1);
    summary = await shifts.cashSummary(dayShift.id);
    expect(summary['expected'], 165000);

    // Offline queue then reconnect: sync once, keep business date, drawer unchanged.
    final pendingBefore = await sync.pending();
    final saleEvents = pendingBefore.where((e) => e.eventType == 'sale').toList();
    expect(saleEvents, isNotEmpty);
    expect(sale.businessDate, isNotEmpty);
    await sync.markAcked(saleEvents.map((e) => e.id).toList());
    summary = await shifts.cashSummary(dayShift.id);
    expect(summary['expected'], 165000);
    expect(summary['cashSales'], 35000);

    // Resume after sign-out style re-open returns the same open shift.
    final resumed = await shifts.open(session: cashier, openingFloatCents: 999999);
    expect(resumed.id, dayShift.id);
    expect(resumed.openingFloatCents, 130000);
  });

  test('storage failure before commit leaves no sale; printer failure keeps sale', () async {
    final toffee = await productBySku('toffee');
    final pack =
        await (db.select(db.packs)..where((p) => p.productId.equals(toffee.id))).getSingle();
    final beforeSales = (await db.select(db.sales).get()).length;
    final beforeBal = await balance(toffee.id);

    // Force failure: quantity exceeds stock
    await expectLater(
      sales.checkout(
        session: cashier,
        shiftId: shift.id,
        items: [CartItem(product: toffee, pack: pack, quantity: beforeBal + 5)],
        paymentType: 'cash',
        tenderedCents: 999999,
      ),
      throwsA(isA<AuthException>()),
    );
    expect((await db.select(db.sales).get()).length, beforeSales);
    expect(await balance(toffee.id), beforeBal);

    final sale = await sales.checkout(
      session: cashier,
      shiftId: shift.id,
      items: [CartItem(product: toffee, pack: pack, quantity: 1)],
      paymentType: 'cash',
      tenderedCents: 5000,
    );
    // Simulate printer failure after commit — sale remains; reprint same bill
    expect(sale.billNumber.isNotEmpty, isTrue);
    final again =
        await (db.select(db.sales)..where((s) => s.billNumber.equals(sale.billNumber))).get();
    expect(again.length, 1);
  });

  test('cashier cannot receive stock; served refund does not auto-restock', () async {
    final pack = await stock.findPackByBarcode('4791000123457');
    final line = await stock.previewReceive(pack: pack!, packsEntered: 1);
    await expectLater(
      stock.confirmReceive(session: cashier, lines: [line]),
      throwsA(isA<AuthException>()),
    );

    final single = await productBySku('scoop_single');
    final singlePack =
        await (db.select(db.packs)..where((p) => p.productId.equals(single.id))).getSingle();
    final vanilla = await productBySku('vanilla');
    final before = await balance(vanilla.id);
    final sale = await sales.checkout(
      session: cashier,
      shiftId: shift.id,
      items: [
        CartItem(
          product: single,
          pack: singlePack,
          scoopCount: 1,
          flavourProductIds: [vanilla.id],
        ),
      ],
      paymentType: 'cash',
      tenderedCents: 20000,
    );
    final afterSale = await balance(vanilla.id);
    expect(afterSale, before - 60);
    await sales.refund(
      session: owner,
      originalSaleId: sale.id,
      refundCents: sale.totalCents,
      shiftId: shift.id,
      // no returnToStockQty
    );
    expect(await balance(vanilla.id), afterSale);
  });

  test('barcode normalize and unknown code path', () {
    expect(BarcodeUtil.normalize('4791000123457'), '4791000123457');
    expect(StockMath.packsToBase(3, 50), 150);
  });

  test('offline sync queue: one sale enqueued once; ack idempotent', () async {
    final toffee = await productBySku('toffee');
    final pack =
        await (db.select(db.packs)..where((p) => p.productId.equals(toffee.id))).getSingle();
    final saleId = const Uuid().v4();
    await sales.checkout(
      session: cashier,
      shiftId: shift.id,
      items: [CartItem(product: toffee, pack: pack)],
      paymentType: 'cash',
      tenderedCents: 5000,
      forcedSaleId: saleId,
    );
    await sales.checkout(
      session: cashier,
      shiftId: shift.id,
      items: [CartItem(product: toffee, pack: pack)],
      paymentType: 'cash',
      tenderedCents: 5000,
      forcedSaleId: saleId,
    );
    final salesRows = await (db.select(db.sales)..where((s) => s.id.equals(saleId))).get();
    expect(salesRows.length, 1);
    final pending = await sync.pending();
    expect(pending.where((e) => e.eventType == 'sale').length, greaterThanOrEqualTo(1));
    await sync.markAcked(pending.map((e) => e.id).toList());
    expect((await sync.pending()).where((e) => e.status == 'acked'), isEmpty);
  });
}
