import 'dart:io';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../core/barcode_util.dart';
import '../core/colombo_time.dart';
import '../core/stock_math.dart';
import '../data/db/app_database.dart';
import 'auth_service.dart';
import 'media_store.dart';
import 'sync_queue.dart';

const _uuid = Uuid();

class CatalogService {
  final AppDatabase db;
  final SyncQueue sync;
  final MediaStore media;
  CatalogService(this.db, this.sync, [MediaStore? mediaStore])
      : media = mediaStore ?? MediaStore();

  static String slugSku(String nameEn) {
    final base = nameEn
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_|_$'), '');
    final stub = base.isEmpty ? 'item' : base;
    return '${stub}_${_uuid.v4().substring(0, 6)}';
  }

  Future<List<Product>> listProducts({bool activeOnly = false}) async {
    final q = db.select(db.products);
    if (activeOnly) q.where((p) => p.isActive.equals(true));
    final rows = await q.get();
    rows.sort((a, b) => a.nameEn.toLowerCase().compareTo(b.nameEn.toLowerCase()));
    return rows;
  }

  Future<List<Product>> listFlavours({bool activeOnly = true}) async {
    final q = db.select(db.products)
      ..where((p) => p.category.equals('ice_cream') & p.isSellable.equals(false));
    if (activeOnly) q.where((p) => p.isActive.equals(true));
    final rows = await q.get();
    rows.sort((a, b) => a.nameEn.toLowerCase().compareTo(b.nameEn.toLowerCase()));
    return rows;
  }

  Future<Pack?> defaultPack(String productId) async {
    return (db.select(db.packs)
          ..where((p) => p.productId.equals(productId) & p.isDefaultSell.equals(true)))
        .getSingleOrNull();
  }

  Future<ScoopConfig?> scoopConfig(String productId) async {
    return (db.select(db.scoopConfigs)..where((c) => c.productId.equals(productId)))
        .getSingleOrNull();
  }

  Future<int> balanceOf(String productId) async {
    final bal = await (db.select(db.stockBalances)..where((b) => b.productId.equals(productId)))
        .getSingleOrNull();
    return bal?.quantity ?? 0;
  }

  void _requireCatalogEditor(AuthSession session) {
    if (!session.isOwner && !session.isCashier) {
      throw AuthException('අවසර නැත', 'Not allowed');
    }
  }

  /// Sellable shop item (toffee, juice cup, scoop SKU, bun, etc.).
  /// Cashiers may create sellables; stock opening qty only for owner.
  Future<String> createSellableItem({
    required AuthSession session,
    required String nameEn,
    required String nameSi,
    required String category,
    required String stockUnit,
    required int sellingPriceCents,
    required String imageKey,
    int unitsPerPack = 1,
    int openingQty = 0,
    String? barcode,
    String? sku,
    String? photoSourcePath,
    bool trackStock = true,
  }) async {
    _requireCatalogEditor(session);
    final open = session.isOwner ? openingQty : 0;
    return _insertProduct(
      session: session,
      sku: sku ?? slugSku(nameEn),
      nameEn: nameEn.trim(),
      nameSi: nameSi.trim().isEmpty ? nameEn.trim() : nameSi.trim(),
      category: category,
      stockUnit: stockUnit,
      imageKey: imageKey,
      sellable: true,
      kind: 'sellable',
      trackStock: trackStock,
      sellingPriceCents: sellingPriceCents,
      unitsPerPack: unitsPerPack,
      openingQty: open,
      barcode: barcode,
      photoSourcePath: photoSourcePath,
    );
  }

  /// Stock / ingredient item (owner only).
  Future<String> createStockItem({
    required AuthSession session,
    required String nameEn,
    required String nameSi,
    required String category,
    required String baseUnit,
    required String imageKey,
    int unitsPerPack = 1,
    int openingQty = 0,
    int reorderLevel = 10,
    String? barcode,
    String? sku,
  }) async {
    AuthService(db).requireOwner(session);
    return _insertProduct(
      session: session,
      sku: sku ?? slugSku(nameEn),
      nameEn: nameEn.trim(),
      nameSi: nameSi.trim().isEmpty ? nameEn.trim() : nameSi.trim(),
      category: category,
      stockUnit: baseUnit,
      imageKey: imageKey,
      sellable: false,
      kind: 'stock',
      trackStock: true,
      reorderLevel: reorderLevel,
      sellingPriceCents: 0,
      unitsPerPack: unitsPerPack,
      openingQty: openingQty,
      barcode: barcode,
    );
  }

  /// Ice cream flavour tub (ingredient in grams) + scoop calibration.
  Future<String> createFlavour({
    required AuthSession session,
    required String nameEn,
    required String nameSi,
    required String imageKey,
    int scoopGrams = 60,
    int emptyTubTareGrams = 80,
    int openingGrams = 0,
    int packPriceCents = 0,
    String? barcode,
  }) async {
    AuthService(db).requireOwner(session);
    return _insertProduct(
      session: session,
      sku: slugSku(nameEn),
      nameEn: nameEn.trim(),
      nameSi: nameSi.trim().isEmpty ? nameEn.trim() : nameSi.trim(),
      category: 'ice_cream',
      stockUnit: 'g',
      imageKey: imageKey,
      sellable: false,
      kind: 'stock',
      trackStock: true,
      sellingPriceCents: packPriceCents,
      unitsPerPack: 1,
      openingQty: openingGrams,
      barcode: barcode,
      scoopGrams: scoopGrams,
      emptyTubTareGrams: emptyTubTareGrams,
      packLabel: '${nameEn.trim()} tub',
      packLabelSi: '${nameSi.trim().isEmpty ? nameEn.trim() : nameSi.trim()} ටබ්',
    );
  }

  /// Extra package size for a stock/sellable item (owner).
  Future<String> addPack({
    required AuthSession session,
    required String productId,
    required String label,
    required String labelSi,
    required int unitsPerPack,
    String packKind = 'packet',
    int sellingPriceCents = 0,
    int purchaseCostCents = 0,
    String? barcode,
    bool isDefaultSell = false,
  }) async {
    AuthService(db).requireOwner(session);
    if (unitsPerPack <= 0) {
      throw AuthException('පැකට් ප්‍රමාණය වැරදියි', 'Pack size must be positive');
    }
    final id = _uuid.v4();
    final now = ColomboTime.now();
    await db.transaction(() async {
      if (isDefaultSell) {
        await (db.update(db.packs)..where((p) => p.productId.equals(productId)))
            .write(const PacksCompanion(isDefaultSell: Value(false)));
      }
      await db.into(db.packs).insert(
            PacksCompanion.insert(
              id: id,
              productId: productId,
              label: label.trim(),
              labelSi: labelSi.trim().isEmpty ? label.trim() : labelSi.trim(),
              packKind: Value(packKind),
              unitsPerPack: unitsPerPack,
              sellingPriceCents: sellingPriceCents,
              purchaseCostCents: Value(purchaseCostCents),
              barcode: Value(
                barcode?.trim().isEmpty == true ? null : barcode?.trim(),
              ),
              isDefaultSell: Value(isDefaultSell),
            ),
          );
      if (barcode != null && barcode.trim().isNotEmpty) {
        await _upsertBarcode(session.shop.id, id, barcode.trim(), now);
      }
    });
    return id;
  }

  Future<void> deactivateProduct({
    required AuthSession session,
    required String productId,
  }) async {
    AuthService(db).requireOwner(session);
    await (db.update(db.products)..where((p) => p.id.equals(productId))).write(
      const ProductsCompanion(isActive: Value(false)),
    );
  }

  Future<String> upsertCategory({
    required AuthSession session,
    required String key,
    required String labelEn,
    required String labelSi,
  }) async {
    AuthService(db).requireOwner(session);
    final slug = key
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_|_$'), '');
    final existing = await (db.select(db.shopCategories)
          ..where(
            (c) => c.shopId.equals(session.shop.id) & c.key.equals(slug),
          ))
        .getSingleOrNull();
    if (existing != null) {
      await (db.update(db.shopCategories)..where((c) => c.id.equals(existing.id)))
          .write(
        ShopCategoriesCompanion(
          labelEn: Value(labelEn.trim()),
          labelSi: Value(labelSi.trim().isEmpty ? labelEn.trim() : labelSi.trim()),
          isActive: const Value(true),
        ),
      );
      return existing.id;
    }
    final id = _uuid.v4();
    await db.into(db.shopCategories).insert(
          ShopCategoriesCompanion.insert(
            id: id,
            shopId: session.shop.id,
            key: slug,
            labelEn: labelEn.trim(),
            labelSi: labelSi.trim().isEmpty ? labelEn.trim() : labelSi.trim(),
          ),
        );
    return id;
  }

  Future<String> setUnitConversion({
    required AuthSession session,
    required String stockItemId,
    required String fromUnit,
    required String toUnit,
    required int fromQty,
    required int toQty,
    String? note,
  }) async {
    AuthService(db).requireOwner(session);
    if (toQty <= 0 || fromQty <= 0) {
      throw AuthException('පරිවර්තනය වැරදියි', 'Invalid conversion');
    }
    final id = _uuid.v4();
    await db.into(db.unitConversions).insert(
          UnitConversionsCompanion.insert(
            id: id,
            shopId: session.shop.id,
            stockItemId: stockItemId,
            fromUnit: StockMath.canonicalBaseUnit(fromUnit) ?? fromUnit,
            toUnit: StockMath.canonicalBaseUnit(toUnit) ?? toUnit,
            fromQty: Value(fromQty),
            toQty: toQty,
            note: Value(note),
          ),
        );
    return id;
  }

  Future<String> createVariant({
    required AuthSession session,
    required String sellableProductId,
    required String nameEn,
    required String nameSi,
    required int sellingPriceCents,
    String? flavourLabel,
    String? sizeLabel,
    int scoopCount = 0,
    bool isDefault = false,
  }) async {
    _requireCatalogEditor(session);
    final id = _uuid.v4();
    await db.into(db.productVariants).insert(ProductVariantsCompanion.insert(
          id: id,
          shopId: session.shop.id,
          sellableProductId: sellableProductId,
          nameEn: nameEn.trim(),
          nameSi: nameSi.trim().isEmpty ? nameEn.trim() : nameSi.trim(),
          flavourLabel: Value(flavourLabel),
          sizeLabel: Value(sizeLabel),
          scoopCount: Value(scoopCount),
          sellingPriceCents: sellingPriceCents,
          isDefault: Value(isDefault),
        ));
    return id;
  }

  Future<void> updateProduct({
    required AuthSession session,
    required String productId,
    required String nameEn,
    required String nameSi,
    required String category,
    required String imageKey,
    required bool isActive,
    int? sellingPriceCents,
    int? unitsPerPack,
    String? barcode,
    int? scoopGrams,
    int? emptyTubTareGrams,
    String? photoSourcePath,
    bool clearPhoto = false,
  }) async {
    _requireCatalogEditor(session);
    final now = ColomboTime.now();
    final existingProduct =
        await (db.select(db.products)..where((p) => p.id.equals(productId)))
            .getSingle();
    String? nextPhoto = existingProduct.photoPath;
    if (clearPhoto) {
      await media.deleteIfOwned(existingProduct.photoPath);
      nextPhoto = null;
    } else if (photoSourcePath != null &&
        photoSourcePath != existingProduct.photoPath) {
      final saved = await media.saveImage(
        source: File(photoSourcePath),
        kind: 'product_photo',
      );
      await media.deleteIfOwned(existingProduct.photoPath);
      nextPhoto = saved;
    }
    await db.transaction(() async {
      await (db.update(db.products)..where((p) => p.id.equals(productId))).write(
        ProductsCompanion(
          nameEn: Value(nameEn.trim()),
          nameSi: Value(nameSi.trim().isEmpty ? nameEn.trim() : nameSi.trim()),
          category: Value(category),
          imageKey: Value(imageKey),
          photoPath: Value(nextPhoto),
          isActive: Value(isActive),
        ),
      );
      final pack = await defaultPack(productId);
      if (pack != null) {
        await (db.update(db.packs)..where((p) => p.id.equals(pack.id))).write(
          PacksCompanion(
            label: Value(nameEn.trim()),
            labelSi: Value(nameSi.trim().isEmpty ? nameEn.trim() : nameSi.trim()),
            sellingPriceCents: sellingPriceCents == null
                ? const Value.absent()
                : Value(sellingPriceCents),
            unitsPerPack:
                unitsPerPack == null ? const Value.absent() : Value(unitsPerPack),
            barcode: barcode == null ? const Value.absent() : Value(barcode.trim().isEmpty ? null : barcode.trim()),
          ),
        );
        if (barcode != null && barcode.trim().isNotEmpty) {
          await _upsertBarcode(session.shop.id, pack.id, barcode.trim(), now);
        }
      }
      if (scoopGrams != null) {
        final existing = await scoopConfig(productId);
        if (existing == null) {
          await db.into(db.scoopConfigs).insert(ScoopConfigsCompanion.insert(
                productId: productId,
                scoopGrams: scoopGrams,
                emptyTubTareGrams: Value(emptyTubTareGrams ?? 80),
              ));
        } else {
          await (db.update(db.scoopConfigs)..where((c) => c.productId.equals(productId)))
              .write(ScoopConfigsCompanion(
            scoopGrams: Value(scoopGrams),
            emptyTubTareGrams: emptyTubTareGrams == null
                ? const Value.absent()
                : Value(emptyTubTareGrams),
          ));
        }
      }
      await sync.enqueueInTransaction(
        shopId: session.shop.id,
        deviceId: session.device.id,
        eventType: 'product_update',
        payload: {
          'productId': productId,
          'nameEn': nameEn.trim(),
          'nameSi': nameSi.trim().isEmpty ? nameEn.trim() : nameSi.trim(),
          'category': category,
          'imageKey': imageKey,
          'hasPhoto': nextPhoto != null,
          'isActive': isActive,
          'sellingPriceCents': sellingPriceCents,
          'unitsPerPack': unitsPerPack,
          'barcode': barcode,
          'scoopGrams': scoopGrams,
          'emptyTubTareGrams': emptyTubTareGrams,
          'packId': pack?.id,
        },
      );
    });
  }

  Future<void> addStock({
    required AuthSession session,
    required String productId,
    required int qty,
    String? note,
  }) async {
    AuthService(db).requireOwner(session);
    if (qty <= 0) throw AuthException('ප්‍රමාණය වැරදියි', 'Quantity must be positive');
    final now = ColomboTime.now();
    await db.transaction(() async {
      var bal = await (db.select(db.stockBalances)..where((b) => b.productId.equals(productId)))
          .getSingleOrNull();
      if (bal == null) {
        await db.into(db.stockBalances).insert(StockBalancesCompanion.insert(
              productId: productId,
              quantity: 0,
              updatedAt: now,
            ));
        bal = await (db.select(db.stockBalances)..where((b) => b.productId.equals(productId)))
            .getSingle();
      }
      final newBal = bal.quantity + qty;
      await (db.update(db.stockBalances)..where((b) => b.productId.equals(productId))).write(
        StockBalancesCompanion(quantity: Value(newBal), updatedAt: Value(now)),
      );
      await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
            id: _uuid.v4(),
            shopId: session.shop.id,
            productId: productId,
            reason: 'adjustment_in',
            deltaQty: qty,
            balanceAfter: newBal,
            refType: const Value('adjustment'),
            operatorId: session.user.id,
            note: Value(note),
            createdAt: now,
          ));
      await sync.enqueueInTransaction(
        shopId: session.shop.id,
        deviceId: session.device.id,
        eventType: 'stock_adjust',
        payload: {'productId': productId, 'delta': qty, 'balance': newBal},
      );
    });
  }

  Future<void> setStock({
    required AuthSession session,
    required String productId,
    required int quantity,
    String? note,
  }) async {
    AuthService(db).requireOwner(session);
    if (quantity < 0) throw AuthException('ප්‍රමාණය වැරදියි', 'Quantity cannot be negative');
    final now = ColomboTime.now();
    await db.transaction(() async {
      var bal = await (db.select(db.stockBalances)..where((b) => b.productId.equals(productId)))
          .getSingleOrNull();
      if (bal == null) {
        await db.into(db.stockBalances).insert(StockBalancesCompanion.insert(
              productId: productId,
              quantity: 0,
              updatedAt: now,
            ));
        bal = await (db.select(db.stockBalances)..where((b) => b.productId.equals(productId)))
            .getSingle();
      }
      final delta = quantity - bal.quantity;
      await (db.update(db.stockBalances)..where((b) => b.productId.equals(productId))).write(
        StockBalancesCompanion(quantity: Value(quantity), updatedAt: Value(now)),
      );
      await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
            id: _uuid.v4(),
            shopId: session.shop.id,
            productId: productId,
            reason: 'adjustment_set',
            deltaQty: delta,
            balanceAfter: quantity,
            refType: const Value('adjustment'),
            operatorId: session.user.id,
            note: Value(note),
            createdAt: now,
          ));
      await sync.enqueueInTransaction(
        shopId: session.shop.id,
        deviceId: session.device.id,
        eventType: 'stock_adjust',
        payload: {'productId': productId, 'set': quantity, 'delta': delta},
      );
    });
  }

  Future<String> _insertProduct({
    required AuthSession session,
    required String sku,
    required String nameEn,
    required String nameSi,
    required String category,
    required String stockUnit,
    required String imageKey,
    required bool sellable,
    required int sellingPriceCents,
    required int unitsPerPack,
    required int openingQty,
    String kind = 'sellable',
    bool trackStock = true,
    int reorderLevel = 10,
    String? barcode,
    int? scoopGrams,
    int? emptyTubTareGrams,
    String? packLabel,
    String? packLabelSi,
    String? photoSourcePath,
  }) async {
    if (nameEn.isEmpty) throw AuthException('නම අවශ්‍යයි', 'Name is required');
    final dup = await (db.select(db.products)..where((p) => p.sku.equals(sku))).getSingleOrNull();
    if (dup != null) throw AuthException('SKU දැනටමත් ඇත', 'SKU already exists');

    final productId = _uuid.v4();
    final packId = _uuid.v4();
    final now = ColomboTime.now();
    String? photoPath;
    if (photoSourcePath != null && photoSourcePath.isNotEmpty) {
      photoPath = await media.saveImage(
        source: File(photoSourcePath),
        kind: 'product_photo',
      );
    }

    await db.transaction(() async {
      await db.into(db.products).insert(ProductsCompanion.insert(
            id: productId,
            shopId: session.shop.id,
            sku: sku,
            nameEn: nameEn,
            nameSi: nameSi,
            category: category,
            stockUnit: stockUnit,
            imageKey: Value(imageKey),
            photoPath: Value(photoPath),
            kind: Value(kind),
            baseUnit: Value(stockUnit),
            trackStock: Value(trackStock),
            reorderLevel: Value(reorderLevel),
            isSellable: Value(sellable),
          ));
      await db.into(db.packs).insert(PacksCompanion.insert(
            id: packId,
            productId: productId,
            label: packLabel ?? nameEn,
            labelSi: packLabelSi ?? nameSi,
            packKind: Value(unitsPerPack == 1 ? 'loose' : 'packet'),
            unitsPerPack: unitsPerPack,
            sellingPriceCents: sellingPriceCents,
            barcode: Value(barcode?.trim().isEmpty == true ? null : barcode?.trim()),
            isDefaultSell: const Value(true),
          ));
      if (barcode != null && barcode.trim().isNotEmpty) {
        await _upsertBarcode(session.shop.id, packId, barcode.trim(), now);
      }
      await db.into(db.stockBalances).insert(StockBalancesCompanion.insert(
            productId: productId,
            quantity: openingQty,
            updatedAt: now,
          ));
      if (openingQty > 0) {
        await db.into(db.stockBatches).insert(StockBatchesCompanion.insert(
              id: _uuid.v4(),
              shopId: session.shop.id,
              productId: productId,
              batchCode: Value('OPEN-$sku'),
              qtyPurchased: openingQty,
              qtyRemaining: openingQty,
              purchasedAt: now,
              createdAt: now,
            ));
        await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
              id: _uuid.v4(),
              shopId: session.shop.id,
              productId: productId,
              reason: 'opening',
              deltaQty: openingQty,
              balanceAfter: openingQty,
              refType: const Value('catalog'),
              operatorId: session.user.id,
              createdAt: now,
            ));
      }
      if (scoopGrams != null) {
        await db.into(db.scoopConfigs).insert(ScoopConfigsCompanion.insert(
              productId: productId,
              scoopGrams: scoopGrams,
              emptyTubTareGrams: Value(emptyTubTareGrams ?? 80),
            ));
      }
      await sync.enqueueInTransaction(
        shopId: session.shop.id,
        deviceId: session.device.id,
        eventType: 'product_create',
        payload: {
          'productId': productId,
          'packId': packId,
          'sku': sku,
          'nameEn': nameEn,
          'nameSi': nameSi,
          'category': category,
          'stockUnit': stockUnit,
          'imageKey': imageKey,
          'hasPhoto': photoPath != null,
          'sellable': sellable,
          'kind': kind,
          'baseUnit': stockUnit,
          'trackStock': trackStock,
          'reorderLevel': reorderLevel,
          'isActive': true,
          'sellingPriceCents': sellingPriceCents,
          'unitsPerPack': unitsPerPack,
          'barcode': barcode,
          'openingQty': openingQty,
          'scoopGrams': scoopGrams,
          'emptyTubTareGrams': emptyTubTareGrams,
        },
      );
    });
    return productId;
  }

  Future<void> _upsertBarcode(String shopId, String packId, String raw, DateTime now) async {
    final code = BarcodeUtil.normalize(raw);
    final existing = await (db.select(db.barcodeMaps)..where((b) => b.codeNormalized.equals(code)))
        .getSingleOrNull();
    if (existing != null) {
      if (existing.packId == packId) return;
      throw AuthException('මෙම කේතය දැනටමත් සම්බන්ධයි', 'Code already mapped');
    }
    await db.into(db.barcodeMaps).insert(BarcodeMapsCompanion.insert(
          id: _uuid.v4(),
          shopId: shopId,
          codeNormalized: code,
          packId: packId,
          createdAt: now,
        ));
  }
}
