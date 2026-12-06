import 'dart:io';
import 'dart:typed_data';

import 'package:cools_spot/data/db/app_database.dart';
import 'package:cools_spot/services/auth_service.dart';
import 'package:cools_spot/services/catalog_service.dart';
import 'package:cools_spot/services/demo_seed.dart';
import 'package:cools_spot/services/media_store.dart';
import 'package:cools_spot/services/sales_service.dart';
import 'package:cools_spot/services/shift_service.dart';
import 'package:cools_spot/services/shop_service.dart';
import 'package:cools_spot/services/sync_queue.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

/// Tiny valid 1x1 PNG.
final _pngBytes = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53, 0xDE, 0x00, 0x00, 0x00,
  0x0C, 0x49, 0x44, 0x41, 0x54, 0x08, 0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00,
  0x00, 0x00, 0x03, 0x00, 0x01, 0x00, 0x05, 0xFE, 0xD4, 0xEF, 0x00, 0x00,
  0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.root);
  final String root;
  @override
  Future<String?> getApplicationDocumentsPath() async => root;
}

void main() {
  late Directory tempRoot;
  late AppDatabase db;
  late SyncQueue sync;
  late MediaStore media;
  late CatalogService catalog;
  late ShopService shops;
  late SalesService sales;
  late ShiftService shifts;
  late AuthService auth;
  late AuthSession owner;
  late AuthSession cashier;
  late Shift shift;

  Future<File> makePng(String name) async {
    final file = File(p.join(tempRoot.path, name));
    await file.writeAsBytes(_pngBytes);
    return file;
  }

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('cools_spot_media_test_');
    PathProviderPlatform.instance = _FakePathProvider(tempRoot.path);
    db = AppDatabase.memory();
    sync = SyncQueue(db);
    media = MediaStore();
    catalog = CatalogService(db, sync, media);
    shops = ShopService(db, sync, media);
    sales = SalesService(db, sync);
    shifts = ShiftService(db, sync);
    auth = AuthService(db);
    await seedDemoShop(db, deviceId: 'brand-device', platform: 'windows');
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

  tearDown(() async {
    await db.close();
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test('shop rename + logo preserve sales/users; product photo offline', () async {
    final salesBefore = (await db.select(db.sales).get()).length;
    final usersBefore = (await db.select(db.users).get()).length;
    final shopId = owner.shop.id;

    final logo = await makePng('logo.png');
    final updated = await shops.updateDetails(
      session: owner,
      name: 'Seaside Snacks',
      nameSi: 'මුහුදු කෙටි කෑම',
      logoSourcePath: logo.path,
    );
    expect(updated.id, shopId);
    expect(updated.name, 'Seaside Snacks');
    expect(updated.nameSi, 'මුහුදු කෙටි කෑම');
    expect(MediaStore.fileExists(updated.logoPath), isTrue);
    expect((await db.select(db.sales).get()).length, salesBefore);
    expect((await db.select(db.users).get()).length, usersBefore);

    final bunPhoto = await makePng('fish_bun.png');
    final bunId = await catalog.createSellableItem(
      session: owner,
      nameEn: 'Fish Bun Special',
      nameSi: 'මාළු බනිස් විශේෂ',
      category: 'short_eat',
      stockUnit: 'piece',
      sellingPriceCents: 9000,
      imageKey: 'bun',
      openingQty: 12,
      photoSourcePath: bunPhoto.path,
    );
    final toffeeId = await catalog.createSellableItem(
      session: owner,
      nameEn: 'Plain Toffee',
      nameSi: 'සාමාන්‍ය ටොෆී',
      category: 'toffee',
      stockUnit: 'piece',
      sellingPriceCents: 2000,
      imageKey: 'toffee',
      openingQty: 40,
    );

    final bun = await (db.select(db.products)..where((p) => p.id.equals(bunId)))
        .getSingle();
    final toffee =
        await (db.select(db.products)..where((p) => p.id.equals(toffeeId)))
            .getSingle();
    expect(MediaStore.fileExists(bun.photoPath), isTrue);
    expect(toffee.photoPath, isNull);
    expect(toffee.imageKey, 'toffee');

    // Simulate restart: reopen DB connection to same in-memory is same instance,
    // but re-read rows and confirm media files still exist on disk.
    final shopAgain = await shops.getShop(shopId);
    expect(shopAgain.name, 'Seaside Snacks');
    expect(MediaStore.fileExists(shopAgain.logoPath), isTrue);
    expect(MediaStore.fileExists(bun.photoPath), isTrue);

    final bunPack =
        await (db.select(db.packs)..where((p) => p.productId.equals(bunId)))
            .getSingle();
    final toffeePack =
        await (db.select(db.packs)..where((p) => p.productId.equals(toffeeId)))
            .getSingle();

    final bunSale = await sales.checkout(
      session: cashier,
      shiftId: shift.id,
      items: [CartItem(product: bun, pack: bunPack)],
      paymentType: 'cash',
      tenderedCents: 10000,
    );
    final toffeeSale = await sales.checkout(
      session: cashier,
      shiftId: shift.id,
      items: [CartItem(product: toffee, pack: toffeePack)],
      paymentType: 'cash',
      tenderedCents: 5000,
    );
    expect(bunSale.paymentType, 'cash');
    expect(toffeeSale.paymentType, 'cash');
    expect(bunSale.totalCents, 9000);
    expect(toffeeSale.totalCents, 2000);

    // Existing item receives a photo without changing price or stock.
    final fishBun =
        await (db.select(db.products)..where((p) => p.sku.equals('fish_bun')))
            .getSingle();
    final fishPack =
        await (db.select(db.packs)..where((p) => p.productId.equals(fishBun.id)))
            .getSingle();
    final balBefore =
        await (db.select(db.stockBalances)..where((b) => b.productId.equals(fishBun.id)))
            .getSingle();
    final priceBefore = fishPack.sellingPriceCents;
    final extraPhoto = await makePng('existing_fish.png');
    await catalog.updateProduct(
      session: owner,
      productId: fishBun.id,
      nameEn: fishBun.nameEn,
      nameSi: fishBun.nameSi,
      category: fishBun.category,
      imageKey: fishBun.imageKey ?? 'bun',
      isActive: fishBun.isActive,
      photoSourcePath: extraPhoto.path,
    );
    final fishAfter =
        await (db.select(db.products)..where((p) => p.id.equals(fishBun.id)))
            .getSingle();
    final packAfter =
        await (db.select(db.packs)..where((p) => p.id.equals(fishPack.id)))
            .getSingle();
    final balAfter =
        await (db.select(db.stockBalances)..where((b) => b.productId.equals(fishBun.id)))
            .getSingle();
    expect(MediaStore.fileExists(fishAfter.photoPath), isTrue);
    expect(packAfter.sellingPriceCents, priceBefore);
    expect(balAfter.quantity, balBefore.quantity);
  });
}
