import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../core/colombo_time.dart';
import '../core/pin_hasher.dart';
import '../data/db/app_database.dart';

const _uuid = Uuid();

/// Bump to wipe + reseed local demo DB on next app launch.
const kDemoDataVersion = '5';

/// Documented demo shop credentials (not for live shops).
class DemoCredentials {
  static const shopName = 'Cools Spot Demo';
  static const ownerName = 'Owner';
  static const ownerPin = '1234';
  static const cashierName = 'Cashier';
  static const cashierPin = '0000';
  static const deviceLabel = 'Demo Counter';
}

Future<void> seedDemoShop(
  AppDatabase db, {
  required String deviceId,
  required String platform,
}) async {
  final version = await (db.select(db.appMeta)
        ..where((m) => m.key.equals('demo_data_version')))
      .getSingleOrNull();
  if (version?.value == kDemoDataVersion) return;

  final shops = await db.select(db.shops).get();
  // A live counter has no demo version. Its catalogue must survive restarts.
  if (shops.any((shop) => shop.mode == 'live')) return;
  if (shops.isNotEmpty || version != null) {
    await _wipeLocalDemo(db);
  }

  final now = ColomboTime.now();
  final shopId = _uuid.v4();

  await db.into(db.shops).insert(ShopsCompanion.insert(
        id: shopId,
        name: DemoCredentials.shopName,
        nameSi: const Value('කූල්ස් ස්පොට් ඩෙමෝ'),
        mode: 'demo',
        activeDeviceId: Value(deviceId),
        createdAt: now,
      ));

  await db.into(db.devices).insert(DevicesCompanion.insert(
        id: deviceId,
        shopId: shopId,
        label: DemoCredentials.deviceLabel,
        platform: platform,
        isActiveCounter: const Value(true),
        registeredAt: now,
      ));

  Future<String> addUser(String name, String role, String pin) async {
    final salt = PinHasher.randomSalt();
    final id = _uuid.v4();
    await db.into(db.users).insert(UsersCompanion.insert(
          id: id,
          shopId: shopId,
          displayName: name,
          role: role,
          pinSalt: salt,
          pinHash: PinHasher.hash(pin, salt),
        ));
    return id;
  }

  final ownerId =
      await addUser(DemoCredentials.ownerName, 'owner', DemoCredentials.ownerPin);
  final cashierId = await addUser(
    DemoCredentials.cashierName,
    'cashier',
    DemoCredentials.cashierPin,
  );

  Future<({String productId, String packId})> addProduct({
    required String sku,
    required String nameEn,
    required String nameSi,
    required String category,
    required String stockUnit,
    required int balance,
    required int sellPriceCents,
    required String imageKey,
    int unitsPerPack = 1,
    String? barcode,
    int? scoopGrams,
    String? packLabel,
    String? packLabelSi,
    bool sellable = true,
  }) async {
    final productId = _uuid.v4();
    final kind = sellable ? 'sellable' : 'stock';
    await db.into(db.products).insert(ProductsCompanion.insert(
          id: productId,
          shopId: shopId,
          sku: sku,
          nameEn: nameEn,
          nameSi: nameSi,
          category: category,
          stockUnit: stockUnit,
          imageKey: Value(imageKey),
          kind: Value(kind),
          baseUnit: Value(stockUnit),
          trackStock: const Value(true),
          reorderLevel: Value(stockUnit == 'g' || stockUnit == 'ml' ? 500 : 10),
          isSellable: Value(sellable),
        ));
    final packId = _uuid.v4();
    await db.into(db.packs).insert(PacksCompanion.insert(
          id: packId,
          productId: productId,
          label: packLabel ?? nameEn,
          labelSi: packLabelSi ?? nameSi,
          unitsPerPack: unitsPerPack,
          sellingPriceCents: sellPriceCents,
          barcode: Value(barcode),
          isDefaultSell: const Value(true),
        ));
    if (barcode != null) {
      await db.into(db.barcodeMaps).insert(BarcodeMapsCompanion.insert(
            id: _uuid.v4(),
            shopId: shopId,
            codeNormalized: barcode,
            packId: packId,
            createdAt: now,
          ));
    }
    await db.into(db.stockBalances).insert(StockBalancesCompanion.insert(
          productId: productId,
          quantity: balance,
          updatedAt: now,
        ));
    if (balance > 0) {
      await db.into(db.stockBatches).insert(StockBatchesCompanion.insert(
            id: _uuid.v4(),
            shopId: shopId,
            productId: productId,
            batchCode: Value('OPEN-$sku'),
            qtyPurchased: balance,
            qtyRemaining: balance,
            purchasedAt: now.subtract(const Duration(days: 3)),
            expiryDate: Value(now.add(const Duration(days: 30))),
            createdAt: now,
          ));
    }
    if (scoopGrams != null) {
      await db.into(db.scoopConfigs).insert(ScoopConfigsCompanion.insert(
            productId: productId,
            scoopGrams: scoopGrams,
            emptyTubTareGrams: const Value(80),
          ));
    }
    return (productId: productId, packId: packId);
  }

  final toffee = await addProduct(
    sku: 'toffee',
    nameEn: 'Milk toffee',
    nameSi: 'කිරි ටොෆී',
    category: 'toffee',
    stockUnit: 'piece',
    balance: 320,
    sellPriceCents: 2000,
    imageKey: 'toffee',
    unitsPerPack: 50,
    barcode: '4791000123457',
    packLabel: 'Toffee pack (50)',
    packLabelSi: 'ටොෆී පැකට් (50)',
  );

  final chocolateToffee = await addProduct(
    sku: 'choco_toffee',
    nameEn: 'Chocolate toffee',
    nameSi: 'චොකලට් ටොෆී',
    category: 'toffee',
    stockUnit: 'piece',
    balance: 180,
    sellPriceCents: 2500,
    imageKey: 'toffee',
    barcode: 'CS-CHOCO-TOFFEE',
  );

  final vanilla = await addProduct(
    sku: 'vanilla',
    nameEn: 'Vanilla ice cream',
    nameSi: 'වැනිලා අයිස්ක්‍රීම්',
    category: 'ice_cream',
    stockUnit: 'g',
    balance: 4200,
    sellPriceCents: 0,
    imageKey: 'vanilla',
    scoopGrams: 60,
    barcode: 'CS-VANILLA-TUB',
    packLabel: 'Vanilla tub',
    packLabelSi: 'වැනිලා ටබ්',
    sellable: false,
  );

  final chocolate = await addProduct(
    sku: 'chocolate',
    nameEn: 'Chocolate ice cream',
    nameSi: 'චොකලට් අයිස්ක්‍රීම්',
    category: 'ice_cream',
    stockUnit: 'g',
    balance: 3100,
    sellPriceCents: 0,
    imageKey: 'chocolate',
    scoopGrams: 60,
    barcode: 'CS-CHOCO-TUB',
    sellable: false,
  );

  final strawberry = await addProduct(
    sku: 'strawberry',
    nameEn: 'Strawberry ice cream',
    nameSi: 'ස්ට්‍රෝබෙරි අයිස්ක්‍රීම්',
    category: 'ice_cream',
    stockUnit: 'g',
    balance: 2600,
    sellPriceCents: 0,
    imageKey: 'strawberry',
    scoopGrams: 60,
    barcode: 'CS-STRAW-TUB',
    sellable: false,
  );

  final mangoIce = await addProduct(
    sku: 'mango_ice',
    nameEn: 'Mango ice cream',
    nameSi: 'අඹ අයිස්ක්‍රීම්',
    category: 'ice_cream',
    stockUnit: 'g',
    balance: 2200,
    sellPriceCents: 0,
    imageKey: 'mango',
    scoopGrams: 60,
    barcode: 'CS-MANGO-TUB',
    sellable: false,
  );

  final scoopSingle = await addProduct(
    sku: 'scoop_single',
    nameEn: 'Single scoop',
    nameSi: 'තනි ස්කූප්',
    category: 'ice_cream',
    stockUnit: 'piece',
    balance: 0,
    sellPriceCents: 15000,
    imageKey: 'icecream',
  );
  final scoopDouble = await addProduct(
    sku: 'scoop_double',
    nameEn: 'Double scoop',
    nameSi: 'දෙක ස්කූප්',
    category: 'ice_cream',
    stockUnit: 'piece',
    balance: 0,
    sellPriceCents: 25000,
    imageKey: 'icecream',
  );

  await db.into(db.recipes).insert(RecipesCompanion.insert(
        id: _uuid.v4(),
        sellableProductId: scoopSingle.productId,
        ingredientProductId: vanilla.productId,
        quantityPerSale: 60,
        note: const Value('default flavour vanilla'),
      ));
  await db.into(db.recipes).insert(RecipesCompanion.insert(
        id: _uuid.v4(),
        sellableProductId: scoopDouble.productId,
        ingredientProductId: vanilla.productId,
        quantityPerSale: 120,
        note: const Value('default double vanilla'),
      ));

  Future<void> addRecipeIngredient({
    required String sellableId,
    required String stockId,
    required int qty,
    String? variantId,
  }) async {
    await db.into(db.recipeIngredients).insert(RecipeIngredientsCompanion.insert(
          id: _uuid.v4(),
          shopId: shopId,
          variantId: Value(variantId),
          sellableProductId: sellableId,
          stockItemId: Value(stockId),
          qtyInBaseUnit: qty,
        ));
  }

  // Scoop SKUs keep flavour selection via scoopCount + scoopConfigs
  // (do not pin recipeIngredients here or cashier flavour pick is ignored).

  final singleVanillaVariant = _uuid.v4();
  await db.into(db.productVariants).insert(ProductVariantsCompanion.insert(
        id: singleVanillaVariant,
        shopId: shopId,
        sellableProductId: scoopSingle.productId,
        nameEn: 'Single · Vanilla',
        nameSi: 'තනි · වැනිලා',
        flavourLabel: const Value('Vanilla'),
        sizeLabel: const Value('Single'),
        scoopCount: const Value(1),
        sellingPriceCents: 15000,
        isDefault: const Value(true),
      ));
  await addRecipeIngredient(
    sellableId: scoopSingle.productId,
    stockId: vanilla.productId,
    qty: 60,
    variantId: singleVanillaVariant,
  );

  final fishBun = await addProduct(
    sku: 'fish_bun',
    nameEn: 'Fish bun',
    nameSi: 'මාළු බනිස්',
    category: 'short_eat',
    stockUnit: 'piece',
    balance: 96,
    sellPriceCents: 8000,
    imageKey: 'bun',
    unitsPerPack: 12,
    barcode: 'CS-FISHBUN-TRAY',
    packLabel: 'Fish bun tray (12)',
    packLabelSi: 'මාළු බනිස් තැටිය (12)',
  );

  final vegBun = await addProduct(
    sku: 'veg_bun',
    nameEn: 'Vegetable bun',
    nameSi: 'එළවළු බනිස්',
    category: 'short_eat',
    stockUnit: 'piece',
    balance: 48,
    sellPriceCents: 7000,
    imageKey: 'bun',
    barcode: 'CS-VEGBUN',
  );

  final mangoJuice = await addProduct(
    sku: 'mango_juice',
    nameEn: 'Mango juice',
    nameSi: 'අඹ යුෂ',
    category: 'juice',
    stockUnit: 'ml',
    balance: 4500,
    sellPriceCents: 18000,
    imageKey: 'juice',
    barcode: 'CS-MANGO-JUICE',
  );

  final limeJuice = await addProduct(
    sku: 'lime_juice',
    nameEn: 'Lime juice',
    nameSi: 'දෙහි යුෂ',
    category: 'juice',
    stockUnit: 'ml',
    balance: 3200,
    sellPriceCents: 15000,
    imageKey: 'juice',
    barcode: 'CS-LIME-JUICE',
  );

  final mixedJuice = await addProduct(
    sku: 'mixed_juice',
    nameEn: 'Mixed fruit juice',
    nameSi: 'මිශ්‍ර පලතුරු යුෂ',
    category: 'juice',
    stockUnit: 'ml',
    balance: 2800,
    sellPriceCents: 20000,
    imageKey: 'juice',
    barcode: 'CS-MIX-JUICE',
  );

  final fruit = await addProduct(
    sku: 'mango_fruit',
    nameEn: 'Mango fruit',
    nameSi: 'අඹ',
    category: 'ingredient',
    stockUnit: 'g',
    balance: 8000,
    sellPriceCents: 0,
    imageKey: 'mango',
    sellable: false,
  );

  final snackMix = await addProduct(
    sku: 'snack_mix',
    nameEn: 'Evening snack pack',
    nameSi: 'සවස් කෙටි කෑම',
    category: 'short_eat',
    stockUnit: 'piece',
    balance: 60,
    sellPriceCents: 12000,
    imageKey: 'snack',
    barcode: 'CS-SNACK-MIX',
  );

  final milk = await addProduct(
    sku: 'milk_packet',
    nameEn: 'Milk',
    nameSi: 'කිරි',
    category: 'dairy',
    stockUnit: 'ml',
    balance: 10000,
    sellPriceCents: 0,
    imageKey: 'juice',
    unitsPerPack: 100,
    barcode: 'CS-MILK-100ML',
    packLabel: 'Milk packet 100 ml',
    packLabelSi: 'කිරි පැකට් 100 ml',
    sellable: false,
  );
  final chocolateBar = await addProduct(
    sku: 'chocolate_bar',
    nameEn: 'Chocolate bar',
    nameSi: 'චොකලට් බාර්',
    category: 'toffee',
    stockUnit: 'piece',
    balance: 48,
    sellPriceCents: 5000,
    imageKey: 'toffee',
    unitsPerPack: 24,
    barcode: 'CS-CHOCO-BOX',
    packLabel: 'Chocolate box (24)',
    packLabelSi: 'චොකලට් පෙට්ටිය (24)',
  );
  final cone = await addProduct(
    sku: 'cone',
    nameEn: 'Ice cream cone',
    nameSi: 'කේක් කෝනය',
    category: 'packaging',
    stockUnit: 'piece',
    balance: 200,
    sellPriceCents: 0,
    imageKey: 'icecream',
    sellable: false,
  );
  final tissue = await addProduct(
    sku: 'tissue',
    nameEn: 'Tissue',
    nameSi: 'ටිෂූ',
    category: 'packaging',
    stockUnit: 'piece',
    balance: 500,
    sellPriceCents: 0,
    imageKey: 'snack',
    sellable: false,
  );
  final sprinkles = await addProduct(
    sku: 'sprinkles',
    nameEn: 'Sprinkles',
    nameSi: 'ස්ප්‍රින්කල්ස්',
    category: 'toppings',
    stockUnit: 'g',
    balance: 800,
    sellPriceCents: 0,
    imageKey: 'snack',
    sellable: false,
  );
  final bag = await addProduct(
    sku: 'paper_bag',
    nameEn: 'Paper bag',
    nameSi: 'කඩදාසි බෑගය',
    category: 'packaging',
    stockUnit: 'piece',
    balance: 150,
    sellPriceCents: 0,
    imageKey: 'snack',
    sellable: false,
  );
  final drinkBottle = await addProduct(
    sku: 'bottled_drink',
    nameEn: 'Bottled drink',
    nameSi: 'බෝතල් බීම',
    category: 'drinks',
    stockUnit: 'piece',
    balance: 40,
    sellPriceCents: 10000,
    imageKey: 'juice',
    barcode: 'CS-BOTTLE-DRINK',
  );
  final cup = await addProduct(
    sku: 'paper_cup',
    nameEn: 'Paper cup',
    nameSi: 'කඩදාසි කෝප්පය',
    category: 'packaging',
    stockUnit: 'piece',
    balance: 120,
    sellPriceCents: 0,
    imageKey: 'juice',
    sellable: false,
  );
  final straw = await addProduct(
    sku: 'straw',
    nameEn: 'Straw',
    nameSi: 'ස්ට්‍රෝ',
    category: 'packaging',
    stockUnit: 'piece',
    balance: 200,
    sellPriceCents: 0,
    imageKey: 'juice',
    sellable: false,
  );
  final sugar = await addProduct(
    sku: 'sugar',
    nameEn: 'Sugar',
    nameSi: 'සීනි',
    category: 'ingredient',
    stockUnit: 'g',
    balance: 5000,
    sellPriceCents: 0,
    imageKey: 'snack',
    sellable: false,
  );

  // Fixed chocolate single-scoop cone (flavour locked + supplies).
  final chocoCone = await addProduct(
    sku: 'choco_cone',
    nameEn: 'Chocolate scoop cone',
    nameSi: 'චොකලට් ස්කූප් කේක්',
    category: 'ice_cream',
    stockUnit: 'piece',
    balance: 0,
    sellPriceCents: 18000,
    imageKey: 'icecream',
  );
  await addRecipeIngredient(
    sellableId: chocoCone.productId,
    stockId: chocolate.productId,
    qty: 50,
  );
  await addRecipeIngredient(
    sellableId: chocoCone.productId,
    stockId: cone.productId,
    qty: 1,
  );
  await addRecipeIngredient(
    sellableId: chocoCone.productId,
    stockId: tissue.productId,
    qty: 1,
  );
  await addRecipeIngredient(
    sellableId: chocoCone.productId,
    stockId: sprinkles.productId,
    qty: 3,
  );

  // Toffee packet sellable consumes 10 toffees + 1 bag
  final toffeePacket = await addProduct(
    sku: 'toffee_packet_sell',
    nameEn: 'Toffee packet (10)',
    nameSi: 'ටොෆී පැකට් (10)',
    category: 'toffee',
    stockUnit: 'piece',
    balance: 0,
    sellPriceCents: 15000,
    imageKey: 'toffee',
  );
  await addRecipeIngredient(
    sellableId: toffeePacket.productId,
    stockId: toffee.productId,
    qty: 10,
  );
  await addRecipeIngredient(
    sellableId: toffeePacket.productId,
    stockId: bag.productId,
    qty: 1,
  );

  // Combo: 2 fish buns + drink + bag
  final combo = await addProduct(
    sku: 'bun_drink_combo',
    nameEn: 'Bun + drink combo',
    nameSi: 'බනිස් + බීම',
    category: 'short_eat',
    stockUnit: 'piece',
    balance: 0,
    sellPriceCents: 25000,
    imageKey: 'snack',
  );
  await addRecipeIngredient(
    sellableId: combo.productId,
    stockId: fishBun.productId,
    qty: 2,
  );
  await addRecipeIngredient(
    sellableId: combo.productId,
    stockId: drinkBottle.productId,
    qty: 1,
  );
  await addRecipeIngredient(
    sellableId: combo.productId,
    stockId: bag.productId,
    qty: 1,
  );

  // Prepared mango juice cup: juice + cup + straw (+ optional milk/sugar)
  await addRecipeIngredient(
    sellableId: mangoJuice.productId,
    stockId: cup.productId,
    qty: 1,
  );
  await addRecipeIngredient(
    sellableId: mangoJuice.productId,
    stockId: straw.productId,
    qty: 1,
  );
  await addRecipeIngredient(
    sellableId: mangoJuice.productId,
    stockId: milk.productId,
    qty: 50,
  );
  await addRecipeIngredient(
    sellableId: mangoJuice.productId,
    stockId: sugar.productId,
    qty: 10,
  );

  await addRecipeIngredient(
    sellableId: chocolateBar.productId,
    stockId: chocolateBar.productId,
    qty: 1,
  );
  await addRecipeIngredient(
    sellableId: drinkBottle.productId,
    stockId: drinkBottle.productId,
    qty: 1,
  );

  // Mango piece → grams yield conversion example
  await db.into(db.unitConversions).insert(UnitConversionsCompanion.insert(
        id: _uuid.v4(),
        shopId: shopId,
        stockItemId: fruit.productId,
        fromUnit: 'piece',
        toUnit: 'g',
        fromQty: const Value(1),
        toQty: 180,
        note: const Value('Average usable mango flesh'),
      ));

  await db.into(db.recipes).insert(RecipesCompanion.insert(
        id: _uuid.v4(),
        sellableProductId: mangoJuice.productId,
        ingredientProductId: mangoJuice.productId,
        quantityPerSale: 250,
        note: const Value('cup = 250 ml'),
      ));
  await addRecipeIngredient(
    sellableId: mangoJuice.productId,
    stockId: mangoJuice.productId,
    qty: 250,
  );
  // Piece sellables that hold their own stock
  await addRecipeIngredient(
    sellableId: toffee.productId,
    stockId: toffee.productId,
    qty: 1,
  );
  await addRecipeIngredient(
    sellableId: fishBun.productId,
    stockId: fishBun.productId,
    qty: 1,
  );
  await addRecipeIngredient(
    sellableId: vegBun.productId,
    stockId: vegBun.productId,
    qty: 1,
  );
  await addRecipeIngredient(
    sellableId: snackMix.productId,
    stockId: snackMix.productId,
    qty: 1,
  );
  await addRecipeIngredient(
    sellableId: limeJuice.productId,
    stockId: limeJuice.productId,
    qty: 250,
  );
  await addRecipeIngredient(
    sellableId: mixedJuice.productId,
    stockId: mixedJuice.productId,
    qty: 250,
  );
  await addRecipeIngredient(
    sellableId: chocolateToffee.productId,
    stockId: chocolateToffee.productId,
    qty: 1,
  );

  // Open shift for today + sample closed shifts
  final today = ColomboTime.businessDate(now);
  final shiftId = _uuid.v4();
  await db.into(db.shifts).insert(ShiftsCompanion.insert(
        id: shiftId,
        shopId: shopId,
        deviceId: deviceId,
        openedBy: cashierId,
        openedAt: now.subtract(const Duration(hours: 4)),
        openingFloatCents: 500000,
        businessDate: today,
      ));

  Future<void> addSale({
    required int billSeq,
    required DateTime at,
    required String paymentType,
    required List<({String productId, String packId, String name, int qty, int unitPrice, String unit})>
        lines,
    int? tenderedCents,
  }) async {
    final saleId = _uuid.v4();
    final total =
        lines.fold<int>(0, (s, l) => s + l.qty * l.unitPrice);
    final tendered = paymentType == 'cash'
        ? (tenderedCents ?? total)
        : 0;
    final change = paymentType == 'cash' ? tendered - total : 0;
    final biz = ColomboTime.businessDate(at);
    await db.into(db.sales).insert(SalesCompanion.insert(
          id: saleId,
          shopId: shopId,
          deviceId: deviceId,
          shiftId: shiftId,
          billNumber: 'CS-$billSeq',
          cashierId: cashierId,
          createdAt: at,
          businessDate: biz,
          totalCents: total,
          paymentType: paymentType,
          tenderedCents: Value(tendered),
          changeCents: Value(change),
          qrConfirmed: Value(paymentType == 'qr'),
        ));
    for (final l in lines) {
      await db.into(db.saleLines).insert(SaleLinesCompanion.insert(
            id: _uuid.v4(),
            saleId: saleId,
            productId: l.productId,
            packId: Value(l.packId),
            nameSnapshot: l.name,
            quantity: l.qty,
            unit: l.unit,
            unitPriceCents: l.unitPrice,
            lineTotalCents: l.qty * l.unitPrice,
          ));
    }
  }

  var bill = 1001;
  // Spread demo sales across last 7 days
  for (var dayAgo = 6; dayAgo >= 0; dayAgo--) {
    final day = now.subtract(Duration(days: dayAgo));
    final morning = DateTime(day.year, day.month, day.day, 9, 15);
    final noon = DateTime(day.year, day.month, day.day, 12, 40);
    final evening = DateTime(day.year, day.month, day.day, 17, 20);

    await addSale(
      billSeq: bill++,
      at: morning,
      paymentType: 'cash',
      lines: [
        (
          productId: fishBun.productId,
          packId: fishBun.packId,
          name: 'Fish bun',
          qty: 2 + (dayAgo % 3),
          unitPrice: 8000,
          unit: 'piece',
        ),
        (
          productId: toffee.productId,
          packId: toffee.packId,
          name: 'Milk toffee',
          qty: 3,
          unitPrice: 2000,
          unit: 'piece',
        ),
      ],
      tenderedCents: 50000,
    );
    await addSale(
      billSeq: bill++,
      at: noon,
      paymentType: dayAgo.isEven ? 'qr' : 'cash',
      lines: [
        (
          productId: scoopSingle.productId,
          packId: scoopSingle.packId,
          name: 'Single scoop',
          qty: 2,
          unitPrice: 15000,
          unit: 'piece',
        ),
        (
          productId: mangoJuice.productId,
          packId: mangoJuice.packId,
          name: 'Mango juice',
          qty: 1,
          unitPrice: 18000,
          unit: 'ml',
        ),
      ],
      tenderedCents: 100000,
    );
    await addSale(
      billSeq: bill++,
      at: evening,
      paymentType: 'cash',
      lines: [
        (
          productId: scoopDouble.productId,
          packId: scoopDouble.packId,
          name: 'Double scoop',
          qty: 1 + (dayAgo % 2),
          unitPrice: 25000,
          unit: 'piece',
        ),
        (
          productId: vegBun.productId,
          packId: vegBun.packId,
          name: 'Vegetable bun',
          qty: 2,
          unitPrice: 7000,
          unit: 'piece',
        ),
        (
          productId: limeJuice.productId,
          packId: limeJuice.packId,
          name: 'Lime juice',
          qty: 1,
          unitPrice: 15000,
          unit: 'ml',
        ),
      ],
      tenderedCents: 200000,
    );
  }

  // Extra variety today
  await addSale(
    billSeq: bill++,
    at: now.subtract(const Duration(minutes: 35)),
    paymentType: 'qr',
    lines: [
      (
        productId: mixedJuice.productId,
        packId: mixedJuice.packId,
        name: 'Mixed fruit juice',
        qty: 2,
        unitPrice: 20000,
        unit: 'ml',
      ),
      (
        productId: snackMix.productId,
        packId: snackMix.packId,
        name: 'Evening snack pack',
        qty: 1,
        unitPrice: 12000,
        unit: 'piece',
      ),
      (
        productId: chocolateToffee.productId,
        packId: chocolateToffee.packId,
        name: 'Chocolate toffee',
        qty: 4,
        unitPrice: 2500,
        unit: 'piece',
      ),
    ],
  );

  Future<void> putMeta(String key, String value) async {
    await db.into(db.appMeta).insert(AppMetaCompanion.insert(key: key, value: value));
  }

  await putMeta('demo_fruit_product_id', fruit.productId);
  await putMeta('demo_chocolate_product_id', chocolate.productId);
  await putMeta('demo_vanilla_product_id', vanilla.productId);
  await putMeta('demo_strawberry_product_id', strawberry.productId);
  await putMeta('demo_mango_ice_product_id', mangoIce.productId);
  await putMeta('device_id', deviceId);
  await putMeta('shop_id', shopId);
  await putMeta('sync_seq', '0');
  await putMeta('bill_seq_$shopId', '${bill - 1}');
  await putMeta('demo_data_version', kDemoDataVersion);
  await putMeta('demo_owner_user_id', ownerId);
}

Future<void> _wipeLocalDemo(AppDatabase db) async {
  // Order: dependents first. SQLite usually has FKs off in Drift defaults.
  await db.delete(db.saleLines).go();
  await db.delete(db.sales).go();
  await db.delete(db.stockReceiptLines).go();
  await db.delete(db.stockReceipts).go();
  await db.delete(db.stockMovements).go();
  await db.delete(db.stockCounts).go();
  await db.delete(db.cashMovements).go();
  await db.delete(db.juiceBatches).go();
  await db.delete(db.priceHistory).go();
  await db.delete(db.recipes).go();
  await db.delete(db.scoopConfigs).go();
  await db.delete(db.barcodeMaps).go();
  await db.delete(db.packs).go();
  await db.delete(db.stockBalances).go();
  await db.delete(db.products).go();
  await db.delete(db.shifts).go();
  await db.delete(db.syncEvents).go();
  await db.delete(db.users).go();
  await db.delete(db.devices).go();
  await db.delete(db.shops).go();
  await db.delete(db.appMeta).go();
}
