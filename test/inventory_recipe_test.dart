import 'package:cools_spot/core/stock_math.dart';
import 'package:cools_spot/data/db/app_database.dart';
import 'package:cools_spot/services/auth_service.dart';
import 'package:cools_spot/services/catalog_service.dart';
import 'package:cools_spot/services/demo_seed.dart';
import 'package:cools_spot/services/inventory_service.dart';
import 'package:cools_spot/services/sales_service.dart';
import 'package:cools_spot/services/shift_service.dart';
import 'package:cools_spot/services/sync_queue.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

void main() {
  late AppDatabase db;
  late SyncQueue sync;
  late InventoryService inventory;
  late CatalogService catalog;
  late SalesService sales;
  late ShiftService shifts;
  late AuthService auth;
  late AuthSession owner;
  late AuthSession cashier;
  late Shift shift;

  setUp(() async {
    db = AppDatabase.memory();
    sync = SyncQueue(db);
    inventory = InventoryService(db, sync);
    catalog = CatalogService(db, sync);
    sales = SalesService(db, sync);
    shifts = ShiftService(db, sync);
    auth = AuthService(db);
    await seedDemoShop(db, deviceId: 'inv-device', platform: 'windows');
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
    shift = await shifts.open(session: owner, openingFloatCents: 100000);
  });

  tearDown(() async => db.close());

  Future<int> balance(String productId) async {
    final b = await (db.select(db.stockBalances)..where((x) => x.productId.equals(productId)))
        .getSingle();
    return b.quantity;
  }

  test('create stock + sellable + recipe → sell N drops N×recipe; shortfall blocks; idempotent', () async {
    final stockId = await catalog.createStockItem(
      session: owner,
      nameEn: 'Test syrup',
      nameSi: 'සිරප්',
      category: 'ingredient',
      baseUnit: 'ml',
      imageKey: 'juice',
      openingQty: 1000,
      reorderLevel: 100,
    );
    final sellableId = await catalog.createSellableItem(
      session: cashier,
      nameEn: 'Syrup cup',
      nameSi: 'සිරප් කෝප්පය',
      category: 'juice',
      stockUnit: 'ml',
      sellingPriceCents: 10000,
      imageKey: 'juice',
      openingQty: 0,
    );
    await inventory.setRecipe(
      session: cashier,
      sellableProductId: sellableId,
      lines: [RecipeLine(stockItemId: stockId, qtyInBaseUnit: 100)],
    );

    final sellable =
        await (db.select(db.products)..where((p) => p.id.equals(sellableId))).getSingle();
    final pack =
        await (db.select(db.packs)..where((p) => p.productId.equals(sellableId))).getSingle();

    expect(await balance(stockId), 1000);

    await sales.checkout(
      session: cashier,
      shiftId: shift.id,
      items: [CartItem(product: sellable, pack: pack, quantity: 3)],
      paymentType: 'cash',
      tenderedCents: 30000,
    );
    expect(await balance(stockId), 700);

    await expectLater(
      () => sales.checkout(
        session: cashier,
        shiftId: shift.id,
        items: [CartItem(product: sellable, pack: pack, quantity: 8)],
        paymentType: 'cash',
        tenderedCents: 80000,
      ),
      throwsA(isA<AuthException>()),
    );
    expect(await balance(stockId), 700);

    final saleId = const Uuid().v4();
    await sales.checkout(
      session: cashier,
      shiftId: shift.id,
      items: [CartItem(product: sellable, pack: pack, quantity: 2)],
      paymentType: 'cash',
      tenderedCents: 20000,
      forcedSaleId: saleId,
    );
    await sales.checkout(
      session: cashier,
      shiftId: shift.id,
      items: [CartItem(product: sellable, pack: pack, quantity: 2)],
      paymentType: 'cash',
      tenderedCents: 20000,
      forcedSaleId: saleId,
    );
    expect(await balance(stockId), 500);
  });

  test('FEFO receive + sale consumes earliest expiry first; expired blocked', () async {
    final stockId = await catalog.createStockItem(
      session: owner,
      nameEn: 'FEFO milk',
      nameSi: 'කිරි',
      category: 'ingredient',
      baseUnit: 'ml',
      imageKey: 'juice',
      openingQty: 0,
    );
    final now = DateTime.now();
    await inventory.receivePurchase(
      session: owner,
      productId: stockId,
      packsEntered: 1,
      unitsPerPack: 500,
      expiryDate: now.add(const Duration(days: 2)),
      batchCode: 'NEAR',
    );
    await inventory.receivePurchase(
      session: owner,
      productId: stockId,
      packsEntered: 1,
      unitsPerPack: 500,
      expiryDate: now.add(const Duration(days: 20)),
      batchCode: 'FAR',
    );
    expect(await balance(stockId), 1000);

    final sellableId = await catalog.createSellableItem(
      session: owner,
      nameEn: 'Milk cup',
      nameSi: 'කිරි කෝප්පය',
      category: 'juice',
      stockUnit: 'ml',
      sellingPriceCents: 5000,
      imageKey: 'juice',
    );
    await inventory.setRecipe(
      session: owner,
      sellableProductId: sellableId,
      lines: [RecipeLine(stockItemId: stockId, qtyInBaseUnit: 200)],
    );
    final sellable =
        await (db.select(db.products)..where((p) => p.id.equals(sellableId))).getSingle();
    final pack =
        await (db.select(db.packs)..where((p) => p.productId.equals(sellableId))).getSingle();

    await sales.checkout(
      session: cashier,
      shiftId: shift.id,
      items: [CartItem(product: sellable, pack: pack, quantity: 2)],
      paymentType: 'cash',
      tenderedCents: 10000,
    );

    final batches = await (db.select(db.stockBatches)
          ..where((b) => b.productId.equals(stockId)))
        .get();
    final near = batches.firstWhere((b) => b.batchCode == 'NEAR');
    final far = batches.firstWhere((b) => b.batchCode == 'FAR');
    expect(near.qtyRemaining, 100); // 500 - 400
    expect(far.qtyRemaining, 500);

    // Expire the remaining near batch and far batch → sale should fail.
    await (db.update(db.stockBatches)..where((b) => b.id.equals(near.id))).write(
      StockBatchesCompanion(expiryDate: Value(now.subtract(const Duration(days: 1)))),
    );
    await (db.update(db.stockBatches)..where((b) => b.id.equals(far.id))).write(
      StockBatchesCompanion(expiryDate: Value(now.subtract(const Duration(days: 1)))),
    );
    await expectLater(
      () => sales.checkout(
        session: cashier,
        shiftId: shift.id,
        items: [CartItem(product: sellable, pack: pack, quantity: 1)],
        paymentType: 'cash',
        tenderedCents: 5000,
      ),
      throwsA(isA<AuthException>()),
    );
  });

  test('owner wastage FEFO + inventory summary', () async {
    final vanilla =
        await (db.select(db.products)..where((p) => p.sku.equals('vanilla'))).getSingle();
    final before = await balance(vanilla.id);
    await inventory.recordWastage(
      session: owner,
      productId: vanilla.id,
      qty: 50,
      reason: 'damaged',
      note: 'dropped tub',
    );
    expect(await balance(vanilla.id), before - 50);
    final summary = await inventory.inventorySummary();
    expect(summary['wastageEvents'], greaterThanOrEqualTo(1));
    expect(summary['stockItems'], greaterThan(0));
    expect(summary['valueHint'], isA<int>());
  });

  test('pack conversion milk/toffee + unresolved blocks + COGS snapshot', () async {
    expect(StockMath.toBaseQty(2.5, 'kg'), 2500);
    expect(StockMath.toBaseQty(1.5, 'l'), 1500);
    expect(StockMath.packsToBase(100, 100), 10000);
    expect(StockMath.deliveryTotalCostCents(
      priceIsPerPackage: true,
      priceCents: 50,
      packageCount: 10,
    ), 500);

    final milkId = await catalog.createStockItem(
      session: owner,
      nameEn: 'Packet milk',
      nameSi: 'කිරි',
      category: 'dairy',
      baseUnit: 'ml',
      imageKey: 'juice',
      unitsPerPack: 100,
      openingQty: 0,
    );
    await inventory.receivePurchase(
      session: owner,
      productId: milkId,
      packsEntered: 100,
      unitsPerPack: 100,
      costCents: 200000,
      trackUnopenedPacks: true,
    );
    expect(await balance(milkId), 10000);
    final milkBatches = await (db.select(db.stockBatches)
          ..where((b) => b.productId.equals(milkId)))
        .get();
    expect(milkBatches.single.unopenedPacks, 100);

    final sellableId = await catalog.createSellableItem(
      session: cashier,
      nameEn: 'Fancy juice',
      nameSi: 'යුෂ',
      category: 'juice',
      stockUnit: 'piece',
      sellingPriceCents: 20000,
      imageKey: 'juice',
    );
    await inventory.setRecipe(
      session: cashier,
      sellableProductId: sellableId,
      lines: [
        RecipeLine(
          placeholderName: 'Secret syrup',
          placeholderUnit: 'ml',
          qtyInBaseUnit: 30,
        ),
      ],
    );
    final status = await inventory.sellableStatus(
      product: await (db.select(db.products)..where((p) => p.id.equals(sellableId))).getSingle(),
    );
    expect(status.status, SellableAvailabilityStatus.missingIngredient);

    await inventory.setRecipe(
      session: cashier,
      sellableProductId: sellableId,
      lines: [RecipeLine(stockItemId: milkId, qtyInBaseUnit: 100)],
    );
    final sellable =
        await (db.select(db.products)..where((p) => p.id.equals(sellableId))).getSingle();
    final pack =
        await (db.select(db.packs)..where((p) => p.productId.equals(sellableId))).getSingle();
    final sale = await sales.checkout(
      session: cashier,
      shiftId: shift.id,
      items: [CartItem(product: sellable, pack: pack, quantity: 2)],
      paymentType: 'cash',
      tenderedCents: 40000,
    );
    expect(await balance(milkId), 9800);
    final costs = await (db.select(db.saleIngredientCosts)
          ..where((c) => c.saleId.equals(sale.id)))
        .get();
    expect(costs, isNotEmpty);
    expect(costs.fold<int>(0, (s, c) => s + c.qty), 200);
    final report = await inventory.profitReport(
      shopId: owner.shop.id,
      businessDate: sale.businessDate,
    );
    expect(report['cogsCents'], greaterThan(0));
    expect(report['revenueCents'], greaterThanOrEqualTo(20000));
  });

  test('combo recipe deducts multiple ingredients', () async {
    final bun = await (db.select(db.products)..where((p) => p.sku.equals('fish_bun'))).getSingle();
    final drink =
        await (db.select(db.products)..where((p) => p.sku.equals('bottled_drink'))).getSingle();
    final bag =
        await (db.select(db.products)..where((p) => p.sku.equals('paper_bag'))).getSingle();
    final combo =
        await (db.select(db.products)..where((p) => p.sku.equals('bun_drink_combo'))).getSingle();
    final pack =
        await (db.select(db.packs)..where((p) => p.productId.equals(combo.id))).getSingle();
    final bunBefore = await balance(bun.id);
    final drinkBefore = await balance(drink.id);
    final bagBefore = await balance(bag.id);
    await sales.checkout(
      session: cashier,
      shiftId: shift.id,
      items: [CartItem(product: combo, pack: pack, quantity: 1)],
      paymentType: 'cash',
      tenderedCents: 25000,
    );
    expect(await balance(bun.id), bunBefore - 2);
    expect(await balance(drink.id), drinkBefore - 1);
    expect(await balance(bag.id), bagBefore - 1);
  });
}
