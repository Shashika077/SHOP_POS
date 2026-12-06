import 'package:cools_spot/core/stock_math.dart';
import 'package:cools_spot/data/db/app_database.dart';
import 'package:cools_spot/services/auth_service.dart';
import 'package:cools_spot/services/catalog_service.dart';
import 'package:cools_spot/services/demo_seed.dart';
import 'package:cools_spot/services/inventory_service.dart';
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
  late InventoryService inventory;
  late CatalogService catalog;
  late SalesService sales;
  late StockService stock;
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
    stock = StockService(db, sync);
    shifts = ShiftService(db, sync);
    auth = AuthService(db);
    await seedDemoShop(db, deviceId: 'four-fixes', platform: 'windows');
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
    shift = await shifts.open(session: owner, openingFloatCents: 200000);
  });

  tearDown(() async => db.close());

  Future<Product> bySku(String sku) =>
      (db.select(db.products)..where((p) => p.sku.equals(sku))).getSingle();

  Future<int> balance(String productId) async {
    final b = await (db.select(db.stockBalances)
          ..where((x) => x.productId.equals(productId)))
        .getSingle();
    return b.quantity;
  }

  group('1. atomic recipe waste', () {
    test('cone+ice cream+tissue waste is atomic and idempotent', () async {
      final chocolate = await bySku('chocolate');
      final cone = await bySku('cone');
      final tissue = await bySku('tissue');
      final sprinkles = await bySku('sprinkles');
      final chocoCone = await bySku('choco_cone');

      final beforeChoco = await balance(chocolate.id);
      final beforeCone = await balance(cone.id);
      final beforeTissue = await balance(tissue.id);
      final beforeSprinkles = await balance(sprinkles.id);

      final opId = const Uuid().v4();
      await stock.recordRecipeUsage(
        session: cashier,
        sellableProductId: chocoCone.id,
        servings: 1,
        shiftId: shift.id,
        reason: 'dropped',
        usageId: opId,
      );

      expect(await balance(chocolate.id), beforeChoco - 50);
      expect(await balance(cone.id), beforeCone - 1);
      expect(await balance(tissue.id), beforeTissue - 1);
      expect(await balance(sprinkles.id), beforeSprinkles - 3);

      // Retry same operation ID — no second deduction.
      await stock.recordRecipeUsage(
        session: cashier,
        sellableProductId: chocoCone.id,
        servings: 1,
        shiftId: shift.id,
        reason: 'dropped',
        usageId: opId,
      );
      expect(await balance(chocolate.id), beforeChoco - 50);
      expect(await balance(cone.id), beforeCone - 1);
      expect(await balance(tissue.id), beforeTissue - 1);
      expect(await balance(sprinkles.id), beforeSprinkles - 3);

      final adjs = await (db.select(db.stockAdjustments)
            ..where((a) => a.id.like('$opId:%')))
          .get();
      expect(adjs.length, 4);
      expect(adjs.every((a) => a.operatorId == cashier.user.id), isTrue);
    });

    test('insufficient ingredient rolls back all balances', () async {
      final chocolate = await bySku('chocolate');
      final cone = await bySku('cone');
      final tissue = await bySku('tissue');
      final chocoCone = await bySku('choco_cone');

      // Leave only enough chocolate for zero full servings of 50g.
      await (db.update(db.stockBalances)
            ..where((b) => b.productId.equals(chocolate.id)))
          .write(const StockBalancesCompanion(quantity: Value(10)));
      final batches = await (db.select(db.stockBatches)
            ..where((b) => b.productId.equals(chocolate.id)))
          .get();
      for (final b in batches) {
        await (db.update(db.stockBatches)..where((x) => x.id.equals(b.id)))
            .write(const StockBatchesCompanion(qtyRemaining: Value(0)));
      }
      // Flat balance path or leftover batch — ensure chocolate is short.
      await (db.update(db.stockBalances)
            ..where((b) => b.productId.equals(chocolate.id)))
          .write(const StockBalancesCompanion(quantity: Value(10)));
      if (batches.isNotEmpty) {
        await (db.update(db.stockBatches)
              ..where((x) => x.id.equals(batches.first.id)))
            .write(const StockBatchesCompanion(qtyRemaining: Value(10)));
      }

      final beforeChoco = await balance(chocolate.id);
      final beforeCone = await balance(cone.id);
      final beforeTissue = await balance(tissue.id);

      await expectLater(
        () => stock.recordRecipeUsage(
          session: cashier,
          sellableProductId: chocoCone.id,
          servings: 1,
          shiftId: shift.id,
          reason: 'dropped',
        ),
        throwsA(isA<AuthException>()),
      );

      expect(await balance(chocolate.id), beforeChoco);
      expect(await balance(cone.id), beforeCone);
      expect(await balance(tissue.id), beforeTissue);
    });
  });

  group('2. recipe cost precision', () {
    test('100¢ / 300ml × 150ml = 50¢ without early floor', () {
      expect(
        StockMath.batchTakeCostCents(
          costCents: 100,
          qtyPurchased: 300,
          takeQty: 150,
        ),
        50,
      );
      expect(
        StockMath.pooledQtyCostCents(
          remainingValueCents: 100,
          remainingQty: 300,
          needQty: 150,
        ),
        50,
      );
    });

    test('estimateRecipeCost keeps milli precision then rounds once', () async {
      final stockId = await catalog.createStockItem(
        session: owner,
        nameEn: 'Syrup batch',
        nameSi: 'සිරප්',
        category: 'ingredient',
        baseUnit: 'ml',
        imageKey: 'juice',
        openingQty: 0,
      );
      await inventory.receivePurchase(
        session: owner,
        productId: stockId,
        packsEntered: 1,
        unitsPerPack: 300,
        costCents: 100,
      );
      final sellableId = await catalog.createSellableItem(
        session: owner,
        nameEn: 'Half cup',
        nameSi: 'කෝප්පය',
        category: 'juice',
        stockUnit: 'ml',
        sellingPriceCents: 20000,
        imageKey: 'juice',
      );
      await inventory.setRecipe(
        session: owner,
        sellableProductId: sellableId,
        lines: [RecipeLine(stockItemId: stockId, qtyInBaseUnit: 150)],
      );
      final product =
          await (db.select(db.products)..where((p) => p.id.equals(sellableId)))
              .getSingle();
      final est = await inventory.estimateRecipeCost(
        product: product,
        sellingPriceCents: 20000,
      );
      expect(est.costCents, 50);

      // Sale COGS snapshot matches estimate.
      final pack = await (db.select(db.packs)
            ..where((p) => p.productId.equals(sellableId)))
          .getSingle();
      final sale = await sales.checkout(
        session: cashier,
        shiftId: shift.id,
        items: [CartItem(product: product, pack: pack, quantity: 1)],
        paymentType: 'cash',
        tenderedCents: 20000,
      );
      final costs = await (db.select(db.saleIngredientCosts)
            ..where((c) => c.saleId.equals(sale.id)))
          .get();
      expect(costs.fold<int>(0, (s, c) => s + c.totalCostCents), 50);

      // Later purchase price change must not rewrite historical snapshot.
      await inventory.receivePurchase(
        session: owner,
        productId: stockId,
        packsEntered: 1,
        unitsPerPack: 300,
        costCents: 900,
      );
      final costsAfter = await (db.select(db.saleIngredientCosts)
            ..where((c) => c.saleId.equals(sale.id)))
          .get();
      expect(costsAfter.fold<int>(0, (s, c) => s + c.totalCostCents), 50);
    });
  });

  group('3. checkout retries', () {
    test('retry after final serving sold returns existing sale', () async {
      final stockId = await catalog.createStockItem(
        session: owner,
        nameEn: 'Last scoop base',
        nameSi: 'අවසන්',
        category: 'ingredient',
        baseUnit: 'ml',
        imageKey: 'juice',
        openingQty: 100,
      );
      final sellableId = await catalog.createSellableItem(
        session: owner,
        nameEn: 'Last cup',
        nameSi: 'කෝප්පය',
        category: 'juice',
        stockUnit: 'ml',
        sellingPriceCents: 10000,
        imageKey: 'juice',
      );
      await inventory.setRecipe(
        session: owner,
        sellableProductId: sellableId,
        lines: [RecipeLine(stockItemId: stockId, qtyInBaseUnit: 100)],
      );
      final product =
          await (db.select(db.products)..where((p) => p.id.equals(sellableId)))
              .getSingle();
      final pack = await (db.select(db.packs)
            ..where((p) => p.productId.equals(sellableId)))
          .getSingle();
      final items = [CartItem(product: product, pack: pack, quantity: 1)];
      final saleId = const Uuid().v4();

      final first = await sales.checkout(
        session: cashier,
        shiftId: shift.id,
        items: items,
        paymentType: 'cash',
        tenderedCents: 10000,
        forcedSaleId: saleId,
      );
      expect(await balance(stockId), 0);

      // Stock is zero — retry must still succeed by returning existing sale.
      final retry = await sales.checkout(
        session: cashier,
        shiftId: shift.id,
        items: items,
        paymentType: 'cash',
        tenderedCents: 10000,
        forcedSaleId: saleId,
      );
      expect(retry.id, first.id);
      expect(await balance(stockId), 0);

      final allSales = await (db.select(db.sales)
            ..where((s) => s.id.equals(saleId)))
          .get();
      expect(allSales.length, 1);

      final cash = await (db.select(db.cashMovements)
            ..where((m) => m.shiftId.equals(shift.id) & m.type.equals('sale')))
          .get();
      expect(cash.where((m) => m.amountCents == 10000).length, 1);

      await expectLater(
        () => sales.checkout(
          session: cashier,
          shiftId: shift.id,
          items: [
            CartItem(product: product, pack: pack, quantity: 2),
          ],
          paymentType: 'cash',
          tenderedCents: 20000,
          forcedSaleId: saleId,
        ),
        throwsA(isA<AuthException>()),
      );
    });
  });

  group('4. refunds and returned stock', () {
    test('batch restore, caps, idempotent op, discard without return', () async {
      final stockId = await catalog.createStockItem(
        session: owner,
        nameEn: 'Refund syrup',
        nameSi: 'සිරප්',
        category: 'ingredient',
        baseUnit: 'ml',
        imageKey: 'juice',
        openingQty: 0,
      );
      await inventory.receivePurchase(
        session: owner,
        productId: stockId,
        packsEntered: 1,
        unitsPerPack: 500,
        costCents: 500,
        expiryDate: DateTime.now().add(const Duration(days: 10)),
        batchCode: 'R1',
      );
      final sellableId = await catalog.createSellableItem(
        session: owner,
        nameEn: 'Refund cup',
        nameSi: 'කෝප්පය',
        category: 'juice',
        stockUnit: 'ml',
        sellingPriceCents: 20000,
        imageKey: 'juice',
      );
      await inventory.setRecipe(
        session: owner,
        sellableProductId: sellableId,
        lines: [RecipeLine(stockItemId: stockId, qtyInBaseUnit: 100)],
      );
      final product =
          await (db.select(db.products)..where((p) => p.id.equals(sellableId)))
              .getSingle();
      final pack = await (db.select(db.packs)
            ..where((p) => p.productId.equals(sellableId)))
          .getSingle();
      final sale = await sales.checkout(
        session: cashier,
        shiftId: shift.id,
        items: [CartItem(product: product, pack: pack, quantity: 2)],
        paymentType: 'cash',
        tenderedCents: 40000,
      );
      expect(await balance(stockId), 300);
      final saleCosts = await (db.select(db.saleIngredientCosts)
            ..where((c) => c.saleId.equals(sale.id)))
          .get();
      final soldCogs =
          saleCosts.fold<int>(0, (s, c) => s + c.totalCostCents);

      // Money-only refund (served food discarded) — stock stays consumed.
      final discardOp = const Uuid().v4();
      await sales.refund(
        session: owner,
        originalSaleId: sale.id,
        refundCents: 10000,
        shiftId: shift.id,
        returnToStockQty: const {},
        refundOperationId: discardOp,
      );
      expect(await balance(stockId), 300);
      await sales.refund(
        session: owner,
        originalSaleId: sale.id,
        refundCents: 10000,
        shiftId: shift.id,
        returnToStockQty: const {},
        refundOperationId: discardOp,
      );
      final refundsAfterDiscard = await (db.select(db.sales)
            ..where((s) => s.refundOfSaleId.equals(sale.id)))
          .get();
      expect(refundsAfterDiscard.length, 1);

      // Partial stock return.
      final returnOp = const Uuid().v4();
      await sales.refund(
        session: owner,
        originalSaleId: sale.id,
        refundCents: 10000,
        shiftId: shift.id,
        returnToStockQty: {stockId: 50},
        refundOperationId: returnOp,
      );
      expect(await balance(stockId), 350);

      // Cap: cannot return more than remaining consumed (200 - 50 = 150 left).
      await expectLater(
        () => sales.refund(
          session: owner,
          originalSaleId: sale.id,
          refundCents: 5000,
          shiftId: shift.id,
          returnToStockQty: {stockId: 200},
        ),
        throwsA(isA<AuthException>()),
      );
      expect(await balance(stockId), 350);

      // Cumulative money cannot exceed original.
      await expectLater(
        () => sales.refund(
          session: owner,
          originalSaleId: sale.id,
          refundCents: 25000,
          shiftId: shift.id,
        ),
        throwsA(isA<AuthException>()),
      );

      await expectLater(
        () => sales.refund(
          session: owner,
          originalSaleId: sale.id,
          refundCents: 0,
          shiftId: shift.id,
        ),
        throwsA(isA<AuthException>()),
      );

      final report = await inventory.profitReport(
        shopId: owner.shop.id,
        businessDate: sale.businessDate,
      );
      expect(report['refundCents'], greaterThanOrEqualTo(20000));
      // COGS reduced by returned portion (negative cost rows on refund sale).
      final refundCostRows = await (db.select(db.saleIngredientCosts)
            ..where((c) => c.saleId.equals(returnOp)))
          .get();
      expect(refundCostRows, isNotEmpty);
      final returnedCogs =
          refundCostRows.fold<int>(0, (s, c) => s + c.totalCostCents);
      expect(returnedCogs, lessThan(0));
      expect(soldCogs, greaterThan(0));
      expect(soldCogs + returnedCogs, lessThan(soldCogs));
    });

    test('expired return restores batch but stays non-saleable', () async {
      final stockId = await catalog.createStockItem(
        session: owner,
        nameEn: 'Expiring milk',
        nameSi: 'කිරි',
        category: 'dairy',
        baseUnit: 'ml',
        imageKey: 'juice',
        openingQty: 0,
      );
      final yesterday = DateTime.now().subtract(const Duration(days: 1));
      final tomorrow = DateTime.now().add(const Duration(days: 5));
      await inventory.receivePurchase(
        session: owner,
        productId: stockId,
        packsEntered: 1,
        unitsPerPack: 200,
        costCents: 200,
        expiryDate: tomorrow,
        batchCode: 'FRESH',
      );
      final sellableId = await catalog.createSellableItem(
        session: owner,
        nameEn: 'Milk shot',
        nameSi: 'කිරි',
        category: 'juice',
        stockUnit: 'ml',
        sellingPriceCents: 5000,
        imageKey: 'juice',
      );
      await inventory.setRecipe(
        session: owner,
        sellableProductId: sellableId,
        lines: [RecipeLine(stockItemId: stockId, qtyInBaseUnit: 100)],
      );
      final product =
          await (db.select(db.products)..where((p) => p.id.equals(sellableId)))
              .getSingle();
      final pack = await (db.select(db.packs)
            ..where((p) => p.productId.equals(sellableId)))
          .getSingle();
      final sale = await sales.checkout(
        session: cashier,
        shiftId: shift.id,
        items: [CartItem(product: product, pack: pack, quantity: 1)],
        paymentType: 'cash',
        tenderedCents: 5000,
      );
      final batch = (await (db.select(db.stockBatches)
                ..where((b) => b.productId.equals(stockId)))
            .get())
          .single;
      await (db.update(db.stockBatches)..where((b) => b.id.equals(batch.id)))
          .write(
        StockBatchesCompanion(
          expiryDate: Value(yesterday),
          expiryKnown: const Value(true),
        ),
      );

      await sales.refund(
        session: owner,
        originalSaleId: sale.id,
        refundCents: 5000,
        shiftId: shift.id,
        returnToStockQty: {stockId: 100},
        allowExpiredReturns: true,
      );
      expect(await balance(stockId), 200);
      final restored = await (db.select(db.stockBatches)
            ..where((b) => b.id.equals(batch.id)))
          .getSingle();
      expect(restored.qtyRemaining, 200);

      // Cannot sell from expired restored stock.
      await expectLater(
        () => sales.checkout(
          session: cashier,
          shiftId: shift.id,
          items: [CartItem(product: product, pack: pack, quantity: 1)],
          paymentType: 'cash',
          tenderedCents: 5000,
        ),
        throwsA(isA<AuthException>()),
      );
    });
  });
}
