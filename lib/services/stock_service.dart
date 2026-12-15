import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../core/barcode_util.dart';
import '../core/colombo_time.dart';
import '../core/stock_math.dart';
import '../data/db/app_database.dart';
import 'auth_service.dart';
import 'inventory_service.dart';
import 'sync_queue.dart';

const _uuid = Uuid();

class ReceiveDraftLine {
  final Pack pack;
  final Product product;
  final int packsEntered;
  final int baseQty;
  final int oldBalance;
  final int newBalance;
  final String? barcodeUsed;
  final bool linkBarcodeOnReceive;
  final String? batchExpiry;
  final bool expiryKnown;

  /// Total cost for this line in cents (already resolved per-package vs delivery).
  final int costCents;

  /// Whether price was entered per package (for display).
  final bool priceIsPerPackage;
  final int priceEnteredCents;
  final String? supplierName;
  final String? deliveryRef;
  final bool trackUnopenedPacks;

  ReceiveDraftLine({
    required this.pack,
    required this.product,
    required this.packsEntered,
    required this.baseQty,
    required this.oldBalance,
    required this.newBalance,
    this.barcodeUsed,
    this.linkBarcodeOnReceive = false,
    this.batchExpiry,
    this.expiryKnown = false,
    this.costCents = 0,
    this.priceIsPerPackage = true,
    this.priceEnteredCents = 0,
    this.supplierName,
    this.deliveryRef,
    this.trackUnopenedPacks = true,
  });

  int get equivalentPacksEstimate =>
      StockMath.equivalentPacks(baseQty, pack.unitsPerPack);
}

class StockService {
  final AppDatabase db;
  final SyncQueue sync;
  late final InventoryService inventory;
  StockService(this.db, this.sync) : inventory = InventoryService(db, sync);

  Future<Pack?> findPackByBarcode(String raw) async {
    final code = BarcodeUtil.normalize(raw);
    final map = await (db.select(
      db.barcodeMaps,
    )..where((b) => b.codeNormalized.equals(code))).getSingleOrNull();
    if (map == null) return null;
    return (db.select(
      db.packs,
    )..where((p) => p.id.equals(map.packId))).getSingleOrNull();
  }

  Future<List<Pack>> packsForProduct(
    String productId, {
    bool activeOnly = true,
  }) async {
    final q = db.select(db.packs)..where((p) => p.productId.equals(productId));
    if (activeOnly) q.where((p) => p.isActive.equals(true));
    final rows = await q.get();
    rows.sort((a, b) => a.label.compareTo(b.label));
    return rows;
  }

  Future<ReceiveDraftLine> previewReceive({
    required Pack pack,
    required int packsEntered,
    String? barcodeUsed,
    bool linkBarcodeOnReceive = false,
    String? batchExpiry,
    bool expiryKnown = false,
    int? measuredBaseOverride,
    int? unitsPerPackOverride,
    bool priceIsPerPackage = true,
    int priceEnteredCents = 0,
    String? supplierName,
    String? deliveryRef,
    bool trackUnopenedPacks = true,
  }) async {
    final product = await (db.select(
      db.products,
    )..where((p) => p.id.equals(pack.productId))).getSingle();
    final bal = await (db.select(
      db.stockBalances,
    )..where((b) => b.productId.equals(product.id))).getSingleOrNull();
    final units = unitsPerPackOverride ?? pack.unitsPerPack;
    if (packsEntered <= 0 ||
        units <= 0 ||
        (measuredBaseOverride ?? 1) <= 0 ||
        priceEnteredCents < 0 ||
        !product.isActive ||
        !pack.isActive) {
      throw const FormatException('Invalid delivery');
    }
    final base =
        measuredBaseOverride ?? StockMath.packsToBase(packsEntered, units);
    final totalCost = StockMath.deliveryTotalCostCents(
      priceIsPerPackage: priceIsPerPackage,
      priceCents: priceEnteredCents,
      packageCount: packsEntered,
    );
    final expiry = _parseExpiry(batchExpiry, expiryKnown);
    return ReceiveDraftLine(
      pack: pack.copyWith(unitsPerPack: units),
      product: product,
      packsEntered: packsEntered,
      baseQty: base,
      oldBalance: bal?.quantity ?? 0,
      newBalance: (bal?.quantity ?? 0) + base,
      barcodeUsed: barcodeUsed,
      linkBarcodeOnReceive: linkBarcodeOnReceive,
      batchExpiry: expiry == null ? null : ColomboTime.businessDate(expiry),
      expiryKnown: expiry != null,
      costCents: totalCost,
      priceIsPerPackage: priceIsPerPackage,
      priceEnteredCents: priceEnteredCents,
      supplierName: supplierName,
      deliveryRef: deliveryRef,
      trackUnopenedPacks: trackUnopenedPacks && packsEntered > 0,
    );
  }

  // DateTime.parse rolls invalid days over into the next month.
  DateTime? _parseExpiry(String? raw, bool known) {
    final value = raw?.trim() ?? '';
    if (!known && value.isEmpty) return null;
    final date = DateTime.tryParse(value);
    if (date == null || ColomboTime.businessDate(date) != value) {
      throw const FormatException('Invalid expiry date');
    }
    return date;
  }

  /// Confirm delivery: one commit, idempotent if same receipt id reused by caller.
  Future<String> confirmReceive({
    required AuthSession session,
    required List<ReceiveDraftLine> lines,
    String? deliveryRef,
    String? receiptId,
  }) async {
    AuthService(db).requireOwner(session);
    if (lines.isEmpty) {
      throw AuthException('අයිතම නැත', 'No lines');
    }
    final id = receiptId ?? _uuid.v4();
    final now = ColomboTime.now();

    await db.transaction(() async {
      final existing = await (db.select(
        db.stockReceipts,
      )..where((r) => r.id.equals(id))).getSingleOrNull();
      if (existing != null) return;

      await db
          .into(db.stockReceipts)
          .insert(
            StockReceiptsCompanion.insert(
              id: id,
              shopId: session.shop.id,
              deviceId: session.device.id,
              operatorId: session.user.id,
              createdAt: now,
              deliveryRef: Value(deliveryRef ?? lines.first.deliveryRef),
            ),
          );

      final stockItems = {
        for (final p in await inventory.listStockItems())
          if (p.shopId == session.shop.id) p.id: p,
      };
      final received = <Map<String, Object?>>[];
      for (final line in lines) {
        final product = stockItems[line.product.id];
        if (product == null || product.baseUnit != line.product.baseUnit) {
          throw AuthException(
            'තොග අයිතමයක් තෝරන්න',
            'Choose an active stock item',
          );
        }
        final pack = await (db.select(
          db.packs,
        )..where((p) => p.id.equals(line.pack.id))).getSingleOrNull();
        if (line.baseQty <= 0 ||
            line.packsEntered <= 0 ||
            line.costCents < 0 ||
            line.pack.unitsPerPack <= 0 ||
            pack == null ||
            !pack.isActive ||
            pack.productId != product.id) {
          throw const FormatException('Invalid delivery');
        }
        if (line.linkBarcodeOnReceive) {
          final code = line.barcodeUsed ?? '';
          if (!BarcodeUtil.looksLikeProductCode(code)) {
            throw const FormatException('Invalid barcode');
          }
          await linkBarcode(session: session, rawCode: code, packId: pack.id);
        }
        final bal = await (db.select(
          db.stockBalances,
        )..where((b) => b.productId.equals(product.id))).getSingleOrNull();
        final oldBalance = bal?.quantity ?? 0;
        final lineId = _uuid.v4();
        final batchId = _uuid.v4();
        final expiry = _parseExpiry(line.batchExpiry, line.expiryKnown);
        String? supplierId;
        final supplierName = line.supplierName?.trim();
        if (supplierName != null && supplierName.isNotEmpty) {
          supplierId = _uuid.v4();
          await db
              .into(db.suppliers)
              .insert(
                SuppliersCompanion.insert(
                  id: supplierId,
                  shopId: session.shop.id,
                  name: supplierName,
                ),
              );
        }
        await db
            .into(db.stockBatches)
            .insert(
              StockBatchesCompanion.insert(
                id: batchId,
                shopId: session.shop.id,
                productId: product.id,
                purchaseId: Value(id),
                packId: Value(line.pack.id),
                qtyPurchased: line.baseQty,
                qtyRemaining: line.baseQty,
                unitsPerPackSnapshot: Value(line.pack.unitsPerPack),
                unopenedPacks: Value(
                  line.trackUnopenedPacks ? line.packsEntered : null,
                ),
                costCents: Value(line.costCents),
                supplierId: Value(supplierId),
                purchasedAt: now,
                receivedAt: Value(now),
                expiryDate: Value(expiry),
                expiryKnown: Value(expiry != null),
                createdAt: now,
              ),
            );
        final newBal = oldBalance + line.baseQty;
        await db
            .into(db.stockBalances)
            .insertOnConflictUpdate(
              StockBalancesCompanion.insert(
                productId: product.id,
                quantity: newBal,
                updatedAt: now,
              ),
            );
        received.add({
          'batchId': batchId,
          'productId': product.id,
          'baseQty': line.baseQty,
          'expiry': expiry?.toIso8601String(),
        });
        await db
            .into(db.stockReceiptLines)
            .insert(
              StockReceiptLinesCompanion.insert(
                id: lineId,
                receiptId: id,
                productId: line.product.id,
                packId: Value(line.pack.id),
                packsEntered: Value(line.packsEntered),
                unitsPerPackSnapshot: Value(line.pack.unitsPerPack),
                baseQtyAdded: line.baseQty,
                oldBalance: oldBalance,
                newBalance: newBal,
                batchExpiry: Value(line.batchExpiry),
                barcodeUsed: Value(line.barcodeUsed),
              ),
            );
        await db
            .into(db.stockMovements)
            .insert(
              StockMovementsCompanion.insert(
                id: _uuid.v4(),
                shopId: session.shop.id,
                productId: line.product.id,
                reason: 'receive',
                deltaQty: line.baseQty,
                balanceAfter: newBal,
                refType: const Value('stock_receipt'),
                refId: Value(id),
                operatorId: session.user.id,
                createdAt: now,
              ),
            );
      }

      await sync.enqueueInTransaction(
        shopId: session.shop.id,
        deviceId: session.device.id,
        eventType: 'stock_receive',
        payload: {'receiptId': id, 'lines': received},
      );
    });
    return id;
  }

  Future<void> linkBarcode({
    required AuthSession session,
    required String rawCode,
    required String packId,
  }) async {
    AuthService(db).requireOwner(session);
    final code = BarcodeUtil.normalize(rawCode);
    final existing = await (db.select(
      db.barcodeMaps,
    )..where((b) => b.codeNormalized.equals(code))).getSingleOrNull();
    if (existing != null && existing.packId != packId) {
      throw AuthException('මෙම කේතය දැනටමත් සම්බන්ධයි', 'Code already mapped');
    }
    if (existing != null) return;
    await db
        .into(db.barcodeMaps)
        .insert(
          BarcodeMapsCompanion.insert(
            id: _uuid.v4(),
            shopId: session.shop.id,
            codeNormalized: code,
            packId: packId,
            createdAt: ColomboTime.now(),
          ),
        );
  }

  Future<StockCount> recordCount({
    required AuthSession session,
    required String productId,
    required int measuredQty,
    String? shiftId,
    String? note,
    bool applyVariance = false,
  }) async {
    AuthService(db).requireOwner(session);
    final bal = await (db.select(
      db.stockBalances,
    )..where((b) => b.productId.equals(productId))).getSingle();
    final variance = StockMath.unexplainedShortage(
      expectedGrams: bal.quantity,
      measuredGrams: measuredQty,
    );
    final id = _uuid.v4();
    final now = ColomboTime.now();
    await db.transaction(() async {
      await db
          .into(db.stockCounts)
          .insert(
            StockCountsCompanion.insert(
              id: id,
              shopId: session.shop.id,
              shiftId: Value(shiftId),
              productId: productId,
              expectedQty: bal.quantity,
              measuredQty: measuredQty,
              varianceQty: variance,
              operatorId: session.user.id,
              note: Value(note),
              createdAt: now,
            ),
          );
      if (applyVariance && variance != 0) {
        // Set balance to measured; adjust newest batch or flat balance.
        await (db.update(
          db.stockBalances,
        )..where((b) => b.productId.equals(productId))).write(
          StockBalancesCompanion(
            quantity: Value(measuredQty),
            updatedAt: Value(now),
          ),
        );
        final batches = await (db.select(
          db.stockBatches,
        )..where((b) => b.productId.equals(productId))).get();
        if (batches.isNotEmpty) {
          // Scale remaining proportionally, or put difference on latest batch.
          final total = batches.fold<int>(0, (s, b) => s + b.qtyRemaining);
          if (total > 0 && measuredQty >= 0) {
            var assigned = 0;
            for (var i = 0; i < batches.length; i++) {
              final b = batches[i];
              final isLast = i == batches.length - 1;
              final share = isLast
                  ? (measuredQty - assigned)
                  : ((b.qtyRemaining * measuredQty) ~/ total);
              assigned += share;
              await (db.update(db.stockBatches)
                    ..where((x) => x.id.equals(b.id)))
                  .write(StockBatchesCompanion(qtyRemaining: Value(share)));
            }
          }
        }
        await db
            .into(db.stockMovements)
            .insert(
              StockMovementsCompanion.insert(
                id: _uuid.v4(),
                shopId: session.shop.id,
                productId: productId,
                reason: 'count',
                deltaQty: measuredQty - bal.quantity,
                balanceAfter: measuredQty,
                refType: const Value('stock_count'),
                refId: Value(id),
                operatorId: session.user.id,
                shiftId: Value(shiftId),
                note: Value(note ?? 'count_reconcile'),
                createdAt: now,
              ),
            );
        await db
            .into(db.stockAdjustments)
            .insert(
              StockAdjustmentsCompanion.insert(
                id: _uuid.v4(),
                shopId: session.shop.id,
                productId: productId,
                qty: variance.abs(),
                reason: 'correction',
                note: Value(note ?? 'Physical count reconcile'),
                operatorId: session.user.id,
                shiftId: Value(shiftId),
                createdAt: now,
              ),
            );
      }
      await sync.enqueueInTransaction(
        shopId: session.shop.id,
        deviceId: session.device.id,
        eventType: 'stock_count',
        payload: {
          'countId': id,
          'variance': variance,
          'applied': applyVariance,
        },
      );
    });
    return (db.select(
      db.stockCounts,
    )..where((c) => c.id.equals(id))).getSingle();
  }

  Future<void> openPackage({
    required AuthSession session,
    required String batchId,
    required int packs,
  }) {
    return inventory.openPackage(
      session: session,
      batchId: batchId,
      packs: packs,
    );
  }

  Future<void> recordWaste({
    required AuthSession session,
    required String productId,
    required int qty,
    required String shiftId,
    String? note,
    String? usageId,
    String reason = 'extra_usage',
    String? saleId,
  }) async {
    if (!session.isOwner && !session.isCashier) {
      throw StateError('Sign in to record usage');
    }
    if (qty <= 0) throw FormatException('Quantity must be positive');
    final id = usageId ?? _uuid.v4();
    await db.transaction(() async {
      final prior =
          await (db.select(db.stockMovements)..where(
                (m) =>
                    m.refType.equals('usage') &
                    m.refId.equals(id) &
                    m.productId.equals(productId),
              ))
              .getSingleOrNull();
      if (prior != null) return;

      final now = ColomboTime.now();
      await inventory.consumeStock(
        session: session,
        productId: productId,
        qty: qty,
        now: now,
        reason: 'waste',
        refType: saleId != null ? 'sale' : 'usage',
        refId: saleId ?? id,
        note: note,
        shiftId: shiftId,
        allowExpired: reason == 'expired' || note == 'Expired',
      );
      await db
          .into(db.stockAdjustments)
          .insert(
            StockAdjustmentsCompanion.insert(
              id: id,
              shopId: session.shop.id,
              productId: productId,
              qty: qty,
              reason: reason,
              note: Value(note),
              operatorId: session.user.id,
              shiftId: Value(shiftId),
              createdAt: now,
            ),
          );
      await sync.enqueueInTransaction(
        shopId: session.shop.id,
        deviceId: session.device.id,
        eventType: 'waste',
        payload: {
          'usageId': id,
          'productId': productId,
          'qty': qty,
          'reason': reason,
          'note': note,
          'operatorId': session.user.id,
        },
      );
    });
  }

  /// Waste a whole prepared item (full recipe × servings) atomically.
  /// [usageId] is the stable operation ID — retries return it without re-deducting.
  Future<String> recordRecipeUsage({
    required AuthSession session,
    required String sellableProductId,
    required int servings,
    required String shiftId,
    required String reason,
    String? flavourProductId,
    String? usageId,
  }) async {
    if (!session.isOwner && !session.isCashier) {
      throw StateError('Sign in to record usage');
    }
    if (servings <= 0) throw FormatException('Quantity must be positive');
    final opId = usageId ?? _uuid.v4();
    final product = await (db.select(
      db.products,
    )..where((p) => p.id.equals(sellableProductId))).getSingle();
    final recipe = await inventory.resolveRecipe(
      product: product,
      flavourProductIds: flavourProductId == null
          ? const []
          : [flavourProductId],
      allowEmpty: true,
    );
    if (recipe.isEmpty) {
      throw FormatException(
        'This item has no recipe — pick a stock item instead',
      );
    }

    // Aggregate repeated ingredients before deducting.
    final needs = <String, int>{};
    for (final line in recipe) {
      if (line.isUnresolved) {
        throw AuthException(
          'අමුද්‍රව්‍ය නැත',
          'Unresolved ingredient: ${line.placeholderName}',
        );
      }
      final id = line.stockItemId!;
      needs[id] = (needs[id] ?? 0) + line.qtyInBaseUnit * servings;
    }

    await db.transaction(() async {
      final prior =
          await (db.select(db.stockMovements)..where(
                (m) => m.refType.equals('recipe_usage') & m.refId.equals(opId),
              ))
              .get();
      if (prior.isNotEmpty) return; // idempotent retry

      final now = ColomboTime.now();
      for (final e in needs.entries) {
        if (e.value <= 0) continue;
        final adjId = '$opId:${e.key}';
        await inventory.consumeStock(
          session: session,
          productId: e.key,
          qty: e.value,
          now: now,
          reason: 'waste',
          refType: 'recipe_usage',
          refId: opId,
          note: reason,
          shiftId: shiftId,
          allowExpired: reason == 'expired',
        );
        await db
            .into(db.stockAdjustments)
            .insert(
              StockAdjustmentsCompanion.insert(
                id: adjId,
                shopId: session.shop.id,
                productId: e.key,
                qty: e.value,
                reason: 'extra_usage',
                note: Value('$reason|op:$opId'),
                operatorId: session.user.id,
                shiftId: Value(shiftId),
                createdAt: now,
              ),
            );
      }
      await sync.enqueueInTransaction(
        shopId: session.shop.id,
        deviceId: session.device.id,
        eventType: 'recipe_usage',
        payload: {
          'usageId': opId,
          'sellableProductId': sellableProductId,
          'servings': servings,
          'reason': reason,
          'operatorId': session.user.id,
          'ingredients': {for (final e in needs.entries) e.key: e.value},
        },
      );
    });
    return opId;
  }

  Future<String> prepareJuiceBatch({
    required AuthSession session,
    required String juiceProductId,
    required String fruitProductId,
    required int fruitConsumedQty,
    required int yieldedMl,
    DateTime? expiryDate,
  }) async {
    AuthService(db).requireOwner(session);
    final id = _uuid.v4();
    final now = ColomboTime.now();
    if (fruitConsumedQty <= 0 || yieldedMl <= 0) {
      throw FormatException('Enter positive quantities');
    }
    await db.transaction(() async {
      await inventory.consumeStock(
        session: session,
        productId: fruitProductId,
        qty: fruitConsumedQty,
        now: now,
        reason: 'juice_prep',
        refType: 'juice_batch',
        refId: id,
      );
      final juiceBal = await (db.select(
        db.stockBalances,
      )..where((b) => b.productId.equals(juiceProductId))).getSingle();
      final juiceNew = juiceBal.quantity + yieldedMl;
      await (db.update(
        db.stockBalances,
      )..where((b) => b.productId.equals(juiceProductId))).write(
        StockBalancesCompanion(
          quantity: Value(juiceNew),
          updatedAt: Value(now),
        ),
      );
      await db
          .into(db.stockBatches)
          .insert(
            StockBatchesCompanion.insert(
              id: _uuid.v4(),
              shopId: session.shop.id,
              productId: juiceProductId,
              batchCode: Value('JUICE-$id'),
              qtyPurchased: yieldedMl,
              qtyRemaining: yieldedMl,
              unitsPerPackSnapshot: const Value(1),
              purchasedAt: now,
              receivedAt: Value(now),
              expiryDate: Value(expiryDate),
              expiryKnown: Value(expiryDate != null),
              createdAt: now,
            ),
          );
      await db
          .into(db.juiceBatches)
          .insert(
            JuiceBatchesCompanion.insert(
              id: id,
              shopId: session.shop.id,
              juiceProductId: juiceProductId,
              fruitConsumedQty: fruitConsumedQty,
              fruitProductId: fruitProductId,
              yieldedMl: yieldedMl,
              remainingMl: yieldedMl,
              operatorId: session.user.id,
              createdAt: now,
            ),
          );
      await db
          .into(db.stockMovements)
          .insert(
            StockMovementsCompanion.insert(
              id: _uuid.v4(),
              shopId: session.shop.id,
              productId: juiceProductId,
              reason: 'juice_prep',
              deltaQty: yieldedMl,
              balanceAfter: juiceNew,
              refType: const Value('juice_batch'),
              refId: Value(id),
              operatorId: session.user.id,
              createdAt: now,
            ),
          );
    });
    return id;
  }
}
