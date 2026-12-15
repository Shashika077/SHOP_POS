import 'dart:convert';

import 'package:cools_spot/core/colombo_time.dart';
import 'package:cools_spot/data/db/app_database.dart';
import 'package:cools_spot/services/auth_service.dart';
import 'package:cools_spot/services/catalog_service.dart';
import 'package:cools_spot/services/demo_seed.dart';
import 'package:cools_spot/services/inventory_service.dart';
import 'package:cools_spot/services/sales_service.dart';
import 'package:cools_spot/services/shift_service.dart';
import 'package:cools_spot/services/sync_queue.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late SyncQueue sync;
  late InventoryService inventory;
  late CatalogService catalog;
  late SalesService sales;
  late AuthSession owner;
  late AuthSession cashier;
  late Shift shift;

  setUp(() async {
    db = AppDatabase.memory();
    sync = SyncQueue(db);
    inventory = InventoryService(db, sync);
    catalog = CatalogService(db, sync);
    sales = SalesService(db, sync);
    await seedDemoShop(db, deviceId: 'recipe-checkout', platform: 'windows');
    owner = await AuthService(db).signIn(pin: DemoCredentials.ownerPin);
    cashier = await AuthService(db).signIn(pin: DemoCredentials.cashierPin);
    shift = await ShiftService(
      db,
      sync,
    ).open(session: owner, openingFloatCents: 10000);
  });

  tearDown(() => db.close());

  Future<String> stock(String name, int quantity, {int pack = 1}) =>
      catalog.createStockItem(
        session: owner,
        nameEn: name,
        nameSi: '',
        category: pack == 1 ? 'packaging' : 'ice_cream',
        baseUnit: pack == 1 ? 'piece' : 'ml',
        imageKey: 'icecream',
        openingQty: quantity,
        unitsPerPack: pack,
      );

  RecipeLine use(String id, int qty) =>
      RecipeLine(stockItemId: id, qtyInBaseUnit: qty);

  Future<CartItem> sellingItem(String name, List<RecipeLine> recipe) async {
    final id = await catalog.createSellableItem(
      session: cashier,
      nameEn: name,
      nameSi: '',
      category: 'ice_cream',
      stockUnit: 'piece',
      sellingPriceCents: 15000,
      imageKey: 'icecream',
      recipe: recipe,
    );
    return CartItem(
      product: await (db.select(
        db.products,
      )..where((p) => p.id.equals(id))).getSingle(),
      pack: await catalog.defaultPack(id),
    );
  }

  Future<Sale> sell(List<CartItem> items, {String? saleId}) => sales.checkout(
    session: cashier,
    shiftId: shift.id,
    paymentType: 'cash',
    tenderedCents: 1000000,
    items: items,
    forcedSaleId: saleId,
  );

  test('5 x 5 L tubs, cones and tissues are used once per serving', () async {
    final ice = await stock('Vanilla tubs', 0, pack: 5000);
    final cones = await stock('Waffle cones', 100);
    final tissues = await stock('Napkins', 24);
    await inventory.receivePurchase(
      session: owner,
      productId: ice,
      packsEntered: 5,
      unitsPerPack: 5000,
    );
    final cone = await sellingItem('Vanilla cone', [
      use(ice, 125),
      use(cones, 1),
      use(tissues, 2),
    ]);
    expect(await inventory.usesLegacyScoops(cone.product), isFalse);
    expect((await sales.validateCartItem(cone)).maxQuantity, 12);
    cone.quantity = 3;
    final sale = await sell([cone]);
    await sell([cone], saleId: sale.id);
    expect(await inventory.availableQuantities([ice, cones, tissues]), {
      ice: 24625,
      cones: 97,
      tissues: 18,
    });
    final batch = await (db.select(
      db.stockBatches,
    )..where((b) => b.productId.equals(ice))).getSingle();
    expect(batch.qtyRemaining, 24625);
    expect(batch.unopenedPacks, 4);
    final syncEvent = (await sync.pending()).singleWhere(
      (e) =>
          e.eventType == 'sale' &&
          jsonDecode(e.payloadJson)['saleId'] == sale.id,
    );
    final takes = jsonDecode(syncEvent.payloadJson)['stockDeductions'] as List;
    expect(
      {for (final t in takes) t['productId']: t['qty']},
      {ice: 375, cones: 3, tissues: 6},
    );
    expect(takes.firstWhere((t) => t['productId'] == ice)['batchId'], batch.id);
  });

  test(
    'shared and repeated ingredients limit the entire order before payment',
    () async {
      final cups = await stock('Bowls', 5);
      final spoons = await stock('Spoons', 40);
      final small = await sellingItem('Small', [use(cups, 1), use(spoons, 1)]);
      final large = await sellingItem('Large', [use(cups, 2)]);
      // Older recipes may list the same ingredient twice.
      await inventory.setRecipe(
        session: owner,
        sellableProductId: large.product.id,
        lines: [use(cups, 1), use(cups, 1)],
      );
      final status = await sales.validateCartItem(large);
      expect(status.maxQuantity, 2);
      expect(status.maxQuantityAfter({cups: 2}), 1);
      small.quantity = 2;
      large.quantity = 2;
      final cart = [small, large];
      final combined = await sales.validateCart(cart);
      expect(combined.status, SellableAvailabilityStatus.insufficientStock);
      expect(combined.detailsEn.single, contains('Bowls'));
      expect(combined.requiredByItem, {cups: 6, spoons: 2});
      expect(combined.availableByItem[cups], 5);
      final before = (await db.select(db.sales).get()).length;
      await expectLater(sell(cart), throwsA(isA<AuthException>()));
      expect((await db.select(db.sales).get()).length, before);
      expect(await catalog.balanceOf(cups), 5);
      expect(await catalog.balanceOf(spoons), 40);
      small.quantity = 1;
      final sale = sell(cart);
      // Cart edits after checkout starts cannot change the charged quantities.
      small.quantity = 20;
      expect((await sale).totalCents, 45000);
      expect(await catalog.balanceOf(cups), 0);
      expect(await catalog.balanceOf(spoons), 39);
    },
  );

  test('partial refunds can return a shared batch across different recipes', () async {
    final cups = await stock('Cups', 2);
    final sale = await sell([
      await sellingItem('Single cup', [use(cups, 1)]),
      await sellingItem('Double scoop cup', [use(cups, 1)]),
    ]);
    expect(await catalog.balanceOf(cups), 0);
    for (final count in [1, 2]) {
      await sales.refund(
        session: owner,
        originalSaleId: sale.id,
        refundCents: 15000,
        shiftId: shift.id,
        returnToStockQty: {cups: 1},
      );
      expect(await inventory.availableQty(cups), count);
    }
  });

  test('invalid ingredients roll back creation and cannot replace a working recipe', () async {
    final stockId = await stock('Cone', 5);
    final cone = await sellingItem('Single', [use(stockId, 1)]);
    final events = (await sync.pending()).length;
    for (final lines in <List<RecipeLine>>[
      [],
      [use(stockId, 0)],
      [use(stockId, -2)],
      [use('missing', 1)],
      [use(cone.product.id, 1)],
    ]) {
      await expectLater(
        sellingItem('Invalid', lines),
        throwsA(isA<AuthException>()),
      );
      await expectLater(
        inventory.setRecipe(
          session: cashier,
          sellableProductId: cone.product.id,
          lines: lines,
        ),
        throwsA(isA<AuthException>()),
      );
    }
    expect(
      (await inventory.listSellables()).any((p) => p.nameEn == 'Invalid'),
      isFalse,
    );
    expect((await sync.pending()).length, events);
    expect((await sales.validateCartItem(cone)).maxQuantity, 5);
    cone.quantity = 0;
    await expectLater(sell([cone]), throwsA(isA<AuthException>()));
    cone.quantity = 1;
    await catalog.deactivateProduct(session: owner, productId: stockId);
    expect(
      (await sales.validateCartItem(cone)).status,
      SellableAvailabilityStatus.missingIngredient,
    );
    await expectLater(sell([cone]), throwsA(isA<AuthException>()));
    expect(await catalog.balanceOf(stockId), 5);
  });

  test(
    'legacy self-stock items are selectable, recipe-only products are excluded',
    () async {
      final skus = (await inventory.listStockItems()).map((p) => p.sku);
      expect(
        skus,
        containsAll(['fish_bun', 'mango_juice', 'toffee', 'bottled_drink']),
      );
      expect(skus, isNot(contains('bun_drink_combo')));
      expect(skus, isNot(contains('scoop_single')));
      final scoop = (await inventory.listSellables()).singleWhere(
        (p) => p.sku == 'scoop_single',
      );
      expect(await inventory.usesLegacyScoops(scoop), isTrue);
      final ice = await stock('Tub', 5000, pack: 5000);
      await inventory.setRecipe(
        session: cashier,
        sellableProductId: scoop.id,
        lines: [use(ice, 100)],
      );
      expect(await inventory.usesLegacyScoops(scoop), isFalse);
      expect((await inventory.sellableStatus(product: scoop)).maxQuantity, 50);
    },
  );

  test('legacy flat stock and fresh deliveries remain usable, expired batches are excluded', () async {
    final id = await stock('Old stock', 5);
    // Pre-batch balances can coexist with newly received batches.
    await (db.delete(
      db.stockBatches,
    )..where((b) => b.productId.equals(id))).go();
    await inventory.receivePurchase(
      session: owner,
      productId: id,
      packsEntered: 4,
      unitsPerPack: 1,
    );
    await inventory.receivePurchase(
      session: owner,
      productId: id,
      packsEntered: 10,
      unitsPerPack: 1,
      expiryDate: ColomboTime.now().subtract(const Duration(days: 2)),
    );
    await (db.update(db.stockBatches)..where((b) => b.productId.equals(id)))
        .write(const StockBatchesCompanion(expiryKnown: Value(false)));
    final item = await sellingItem('From old stock', [use(id, 1)]);
    expect((await sales.validateCartItem(item)).maxQuantity, 9);
    item.quantity = 9;
    await sell([item]);
    expect(await catalog.balanceOf(id), 10);
    expect(await inventory.availableQty(id), 0);
    item.quantity = 1;
    await expectLater(sell([item]), throwsA(isA<AuthException>()));
  });
}
