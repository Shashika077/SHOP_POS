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
    await seedDemoShop(db, deviceId: 'tank-flow', platform: 'windows');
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
    final b = await (db.select(db.stockBalances)
          ..where((x) => x.productId.equals(productId)))
        .getSingle();
    return b.quantity;
  }

  test('owner adds tank+cone+tissue stock, builds sellable, sale deducts all', () async {
    // 5 × 5L ice cream tanks = 25,000 ml
    final iceId = await catalog.createStockItem(
      session: owner,
      nameEn: 'Vanilla tank',
      nameSi: 'වැනිලා ටැංකිය',
      category: 'ice_cream',
      baseUnit: 'ml',
      imageKey: 'icecream',
      unitsPerPack: 5000,
      openingQty: 25000,
      openingCostCents: 250000,
    );
    final coneId = await catalog.createStockItem(
      session: owner,
      nameEn: 'Waffle cone',
      nameSi: 'කෝන්',
      category: 'packaging',
      baseUnit: 'piece',
      imageKey: 'icecream',
      openingQty: 100,
    );
    final tissueId = await catalog.createStockItem(
      session: owner,
      nameEn: 'Tissue',
      nameSi: 'ටිෂූ',
      category: 'packaging',
      baseUnit: 'piece',
      imageKey: 'bag',
      openingQty: 200,
    );

    expect(await balance(iceId), 25000);
    expect(await balance(coneId), 100);
    expect(await balance(tissueId), 200);

    final sellableId = await catalog.createSellableItem(
      session: owner,
      nameEn: 'Vanilla cone cup',
      nameSi: 'වැනිලා කෝන්',
      category: 'ice_cream',
      stockUnit: 'piece',
      sellingPriceCents: 25000,
      imageKey: 'icecream',
      recipe: [
        RecipeLine(stockItemId: iceId, qtyInBaseUnit: 100), // 100 ml
        RecipeLine(stockItemId: coneId, qtyInBaseUnit: 1),
        RecipeLine(stockItemId: tissueId, qtyInBaseUnit: 1),
      ],
    );

    final product =
        await (db.select(db.products)..where((p) => p.id.equals(sellableId)))
            .getSingle();
    final pack = await (db.select(db.packs)
          ..where((p) => p.productId.equals(sellableId)))
        .getSingle();
    final status = await inventory.sellableStatus(product: product);
    expect(status.canSell, isTrue);
    expect(status.maxQuantity, 100); // limited by ice cream / cone / tissue

    await sales.checkout(
      session: cashier,
      shiftId: shift.id,
      items: [CartItem(product: product, pack: pack, quantity: 3)],
      paymentType: 'cash',
      tenderedCents: 75000,
    );

    expect(await balance(iceId), 24700); // 3 × 100 ml
    expect(await balance(coneId), 97);
    expect(await balance(tissueId), 197);

    final recipe = await inventory.resolveRecipe(product: product);
    expect(recipe.length, 3);
    expect(
      recipe.map((r) => r.stockItemId).toSet(),
      {iceId, coneId, tissueId},
    );
  });
}
