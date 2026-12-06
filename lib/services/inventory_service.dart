import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../core/colombo_time.dart';
import '../core/stock_math.dart';
import '../data/db/app_database.dart';
import 'auth_service.dart';
import 'sync_queue.dart';

const _uuid = Uuid();

class RecipeLine {
  final String? stockItemId;
  final String? placeholderName;
  final String? placeholderUnit;
  final int qtyInBaseUnit;
  final String? note;
  final int sortOrder;

  RecipeLine({
    this.stockItemId,
    this.placeholderName,
    this.placeholderUnit,
    required this.qtyInBaseUnit,
    this.note,
    this.sortOrder = 0,
  });

  bool get isUnresolved =>
      stockItemId == null || stockItemId!.trim().isEmpty;
}

class BatchTake {
  final String? batchId;
  final String stockItemId;
  final int qty;
  final int totalCostCents;

  BatchTake({
    required this.batchId,
    required this.stockItemId,
    required this.qty,
    required this.totalCostCents,
  });
}

enum SellableAvailabilityStatus { ready, missingIngredient, insufficientStock }

class SellableAvailability {
  final SellableAvailabilityStatus status;
  final List<String> detailsEn;
  final List<String> detailsSi;

  const SellableAvailability({
    required this.status,
    this.detailsEn = const [],
    this.detailsSi = const [],
  });

  bool get canSell => status == SellableAvailabilityStatus.ready;
}

class RecipeCostEstimate {
  final int costCents;
  final int sellingPriceCents;
  final bool hasUnresolved;
  final bool costIncomplete;

  const RecipeCostEstimate({
    required this.costCents,
    required this.sellingPriceCents,
    required this.hasUnresolved,
    required this.costIncomplete,
  });

  int get grossProfitCents => sellingPriceCents - costCents;
  double? get grossMarginPct =>
      StockMath.grossMarginPct(revenueCents: sellingPriceCents, cogsCents: costCents);
}

class InventoryService {
  final AppDatabase db;
  final SyncQueue sync;
  InventoryService(this.db, this.sync);

  Future<List<Product>> listStockItems({bool activeOnly = true}) async {
    final q = db.select(db.products)
      ..where((p) => p.kind.equals('stock') | (p.isSellable.equals(false)));
    if (activeOnly) q.where((p) => p.isActive.equals(true));
    final rows = await q.get();
    final filtered = rows
        .where((p) => p.kind == 'stock' || (!p.isSellable && p.kind != 'sellable'))
        .toList();
    filtered.sort((a, b) => a.nameEn.compareTo(b.nameEn));
    return filtered;
  }

  Future<List<Product>> listSellables({bool activeOnly = true}) async {
    final q = db.select(db.products)
      ..where((p) => p.kind.equals('sellable') | p.isSellable.equals(true));
    if (activeOnly) q.where((p) => p.isActive.equals(true));
    final rows = await q.get();
    final filtered =
        rows.where((p) => p.isSellable || p.kind == 'sellable').toList();
    filtered.sort((a, b) => a.nameEn.compareTo(b.nameEn));
    return filtered;
  }

  Future<List<ProductVariant>> variantsFor(String sellableId) async {
    final rows = await (db.select(db.productVariants)
          ..where(
            (v) => v.sellableProductId.equals(sellableId) & v.isActive.equals(true),
          ))
        .get();
    rows.sort((a, b) => a.nameEn.compareTo(b.nameEn));
    return rows;
  }

  Future<List<Product>> sellablesNeedingSetup() async {
    final sellables = await listSellables(activeOnly: true);
    final out = <Product>[];
    for (final p in sellables) {
      if (!p.trackStock) continue;
      final recipe = await resolveRecipe(product: p, allowEmpty: true);
      if (recipe.isEmpty || recipe.any((l) => l.isUnresolved)) {
        out.add(p);
      }
    }
    return out;
  }

  /// Resolve recipe for a cart line. Unresolved lines are included (not thrown).
  Future<List<RecipeLine>> resolveRecipe({
    required Product product,
    String? variantId,
    List<String> flavourProductIds = const [],
    int scoopCount = 0,
    bool allowEmpty = false,
  }) async {
    List<RecipeLine> fromRows(List<RecipeIngredient> lines) {
      final sorted = [...lines]
        ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
      return [
        for (final l in sorted)
          RecipeLine(
            stockItemId: l.stockItemId,
            placeholderName: l.placeholderName,
            placeholderUnit: l.placeholderUnit,
            qtyInBaseUnit: l.qtyInBaseUnit,
            note: l.note,
            sortOrder: l.sortOrder,
          ),
      ];
    }

    if (variantId != null) {
      final lines = await (db.select(db.recipeIngredients)
            ..where((r) => r.variantId.equals(variantId)))
          .get();
      if (lines.isNotEmpty) return fromRows(lines);
    }

    final productLines = await (db.select(db.recipeIngredients)
          ..where(
            (r) =>
                r.sellableProductId.equals(product.id) & r.variantId.isNull(),
          ))
        .get();
    if (productLines.isNotEmpty) return fromRows(productLines);

    if (product.category == 'ice_cream' && scoopCount > 0) {
      final flavours = flavourProductIds.isEmpty
          ? await _legacyDefaultFlavour(product.id)
          : flavourProductIds;
      final scoopCfg = await (db.select(db.scoopConfigs)
            ..where((c) => c.productId.equals(flavours.first)))
          .getSingleOrNull();
      final grams = scoopCfg?.scoopGrams ?? 60;
      final ded = StockMath.scoopDeduction(
        scoopGrams: grams,
        flavourIds: flavours,
        scoopCount: scoopCount,
      );
      return [
        for (final e in ded.entries)
          RecipeLine(stockItemId: e.key, qtyInBaseUnit: e.value),
      ];
    }

    final legacy = await (db.select(db.recipes)
          ..where((r) => r.sellableProductId.equals(product.id)))
        .get();
    if (legacy.isNotEmpty) {
      return [
        for (final r in legacy)
          RecipeLine(
            stockItemId: r.ingredientProductId,
            qtyInBaseUnit: r.quantityPerSale,
            note: r.note,
          ),
      ];
    }

    if ((product.baseUnit == 'piece' || product.stockUnit == 'piece') &&
        product.isSellable) {
      final bal = await (db.select(db.stockBalances)
            ..where((b) => b.productId.equals(product.id)))
          .getSingleOrNull();
      if (bal != null) {
        return [RecipeLine(stockItemId: product.id, qtyInBaseUnit: 1)];
      }
    }

    if (!allowEmpty && product.trackStock && product.kind == 'sellable') {
      // Empty recipe — treat as missing setup rather than hard throw at resolve.
      return [];
    }
    return [];
  }

  Future<List<String>> _legacyDefaultFlavour(String sellableId) async {
    final recipes = await (db.select(db.recipes)
          ..where((r) => r.sellableProductId.equals(sellableId)))
        .get();
    if (recipes.isEmpty) {
      throw AuthException('රසකාරක නැත', 'No flavour recipe');
    }
    return [recipes.first.ingredientProductId];
  }

  Future<int> availableQty(String productId, {DateTime? now}) async {
    final at = now ?? ColomboTime.now();
    final today = DateTime(at.year, at.month, at.day);
    final batches = await (db.select(db.stockBatches)
          ..where(
            (b) =>
                b.productId.equals(productId) &
                b.qtyRemaining.isBiggerThanValue(0),
          ))
        .get();
    if (batches.isNotEmpty) {
      return batches.where((b) {
        if (!b.expiryKnown || b.expiryDate == null) return true;
        return !b.expiryDate!.isBefore(today);
      }).fold<int>(0, (s, b) => s + b.qtyRemaining);
    }
    final bal = await (db.select(db.stockBalances)
          ..where((b) => b.productId.equals(productId)))
        .getSingleOrNull();
    return bal?.quantity ?? 0;
  }

  Future<SellableAvailability> sellableStatus({
    required Product product,
    String? variantId,
    List<String> flavourProductIds = const [],
    int scoopCount = 0,
    int quantity = 1,
  }) async {
    final recipe = await resolveRecipe(
      product: product,
      variantId: variantId,
      flavourProductIds: flavourProductIds,
      scoopCount: scoopCount,
      allowEmpty: true,
    );
    if (product.trackStock && recipe.isEmpty) {
      return const SellableAvailability(
        status: SellableAvailabilityStatus.missingIngredient,
        detailsEn: ['No recipe configured'],
        detailsSi: ['වට්ටෝරුව සකසා නැත'],
      );
    }
    final missingEn = <String>[];
    final missingSi = <String>[];
    for (final line in recipe) {
      if (line.isUnresolved) {
        final name = line.placeholderName ?? 'ingredient';
        final unit = line.placeholderUnit ?? '';
        missingEn.add(
          'Missing stock item: $name (${line.qtyInBaseUnit} $unit)',
        );
        missingSi.add(
          'තොග අයිතමය නැත: $name (${line.qtyInBaseUnit} $unit)',
        );
      }
    }
    if (missingEn.isNotEmpty) {
      return SellableAvailability(
        status: SellableAvailabilityStatus.missingIngredient,
        detailsEn: missingEn,
        detailsSi: missingSi,
      );
    }

    final shortEn = <String>[];
    final shortSi = <String>[];
    for (final line in recipe) {
      final need = line.qtyInBaseUnit * quantity;
      if (need <= 0) continue;
      final have = await availableQty(line.stockItemId!);
      if (have < need) {
        final p = await (db.select(db.products)
              ..where((x) => x.id.equals(line.stockItemId!)))
            .getSingleOrNull();
        final name = p?.nameEn ?? line.stockItemId!;
        final nameSi = p?.nameSi ?? name;
        final unit = p?.baseUnit ?? p?.stockUnit ?? '';
        shortEn.add('Need $need $unit $name (have $have)');
        shortSi.add('අවශ්‍ය $need $unit $nameSi (ඇත්තේ $have)');
      }
    }
    if (shortEn.isNotEmpty) {
      return SellableAvailability(
        status: SellableAvailabilityStatus.insufficientStock,
        detailsEn: shortEn,
        detailsSi: shortSi,
      );
    }
    return const SellableAvailability(status: SellableAvailabilityStatus.ready);
  }

  /// Remaining inventory value (cents) and qty for a stock item.
  Future<(int valueCents, int qty)> remainingValueAndQty(String stockItemId) async {
    final batches = await (db.select(db.stockBatches)
          ..where(
            (b) =>
                b.productId.equals(stockItemId) &
                b.qtyRemaining.isBiggerThanValue(0),
          ))
        .get();
    if (batches.isEmpty) return (0, 0);
    var value = 0;
    var qty = 0;
    for (final b in batches) {
      if (b.qtyPurchased <= 0 || b.qtyRemaining <= 0) continue;
      value += StockMath.batchTakeCostCents(
        costCents: b.costCents,
        qtyPurchased: b.qtyPurchased,
        takeQty: b.qtyRemaining,
      );
      qty += b.qtyRemaining;
    }
    return (value, qty);
  }

  /// Cost for [needQty] using pooled remaining value — no per-ml floor before multiply.
  Future<int> costForQtyCents(String stockItemId, int needQty) async {
    final (value, qty) = await remainingValueAndQty(stockItemId);
    return StockMath.pooledQtyCostCents(
      remainingValueCents: value,
      remainingQty: qty,
      needQty: needQty,
    );
  }

  /// Approximate unit cost (cents). Prefer [costForQtyCents] for recipe lines.
  Future<int> weightedAvgUnitCostCents(String stockItemId) async {
    final (value, qty) = await remainingValueAndQty(stockItemId);
    if (qty <= 0) return 0;
    return StockMath.pooledQtyCostCents(
      remainingValueCents: value,
      remainingQty: qty,
      needQty: 1,
    );
  }

  Future<RecipeCostEstimate> estimateRecipeCost({
    required Product product,
    required int sellingPriceCents,
    String? variantId,
    List<String> flavourProductIds = const [],
    int scoopCount = 0,
  }) async {
    final recipe = await resolveRecipe(
      product: product,
      variantId: variantId,
      flavourProductIds: flavourProductIds,
      scoopCount: scoopCount,
      allowEmpty: true,
    );
    var costMilli = 0;
    var incomplete = false;
    var unresolved = false;
    for (final line in recipe) {
      if (line.isUnresolved) {
        unresolved = true;
        incomplete = true;
        continue;
      }
      final (value, qty) = await remainingValueAndQty(line.stockItemId!);
      if (value <= 0 || qty <= 0) {
        incomplete = true;
        continue;
      }
      // Keep milli-cents until all lines are summed, then round once.
      costMilli += (value * 1000 * line.qtyInBaseUnit) ~/ qty;
    }
    return RecipeCostEstimate(
      costCents: StockMath.roundMilliToCents(costMilli),
      sellingPriceCents: sellingPriceCents,
      hasUnresolved: unresolved,
      costIncomplete: incomplete,
    );
  }

  /// Restore qty to a specific batch (refund return). Expired batches stay non-saleable via FEFO.
  Future<void> restoreToBatch({
    required AuthSession session,
    required String batchId,
    required int qty,
    required DateTime now,
    required String reason,
    String? refType,
    String? refId,
    String? note,
    String? shiftId,
  }) async {
    if (qty <= 0) return;
    final batch =
        await (db.select(db.stockBatches)..where((b) => b.id.equals(batchId)))
            .getSingle();
    await (db.update(db.stockBatches)..where((b) => b.id.equals(batchId))).write(
      StockBatchesCompanion(qtyRemaining: Value(batch.qtyRemaining + qty)),
    );
    final bal = await (db.select(db.stockBalances)
          ..where((b) => b.productId.equals(batch.productId)))
        .getSingleOrNull();
    final newBal = (bal?.quantity ?? 0) + qty;
    if (bal == null) {
      await db.into(db.stockBalances).insert(
            StockBalancesCompanion.insert(
              productId: batch.productId,
              quantity: qty,
              updatedAt: now,
            ),
          );
    } else {
      await (db.update(db.stockBalances)
            ..where((b) => b.productId.equals(batch.productId)))
          .write(
        StockBalancesCompanion(quantity: Value(newBal), updatedAt: Value(now)),
      );
    }
    await db.into(db.stockMovements).insert(
          StockMovementsCompanion.insert(
            id: _uuid.v4(),
            shopId: session.shop.id,
            productId: batch.productId,
            reason: reason,
            deltaQty: qty,
            balanceAfter: newBal,
            refType: Value(refType),
            refId: Value(refId),
            operatorId: session.user.id,
            shiftId: Value(shiftId),
            note: Value(note),
            createdAt: now,
          ),
        );
  }

  /// Deduct recipe × quantity using FEFO; returns batch takes for COGS.
  Future<List<BatchTake>> deductForSale({
    required AuthSession session,
    required List<RecipeLine> recipe,
    required int saleQuantity,
    required String saleId,
    required DateTime now,
  }) async {
    final takes = <BatchTake>[];
    for (final line in recipe) {
      if (line.isUnresolved) {
        throw AuthException(
          'අමුද්‍රව්‍ය නැත',
          'Unresolved ingredient: ${line.placeholderName ?? "unknown"}',
        );
      }
      final need = line.qtyInBaseUnit * saleQuantity;
      if (need <= 0) continue;
      takes.addAll(
        await _consume(
          session,
          line.stockItemId!,
          need,
          now,
          refType: 'sale',
          refId: saleId,
          reason: 'sale',
        ),
      );
    }
    return takes;
  }

  Future<List<BatchTake>> consumeStock({
    required AuthSession session,
    required String productId,
    required int qty,
    required DateTime now,
    required String reason,
    String? refType,
    String? refId,
    String? note,
    String? shiftId,
    bool allowExpired = false,
  }) {
    return _consume(
      session,
      productId,
      qty,
      now,
      reason: reason,
      refType: refType,
      refId: refId,
      note: note,
      shiftId: shiftId,
      allowExpired: allowExpired,
    );
  }

  Future<List<BatchTake>> _consume(
    AuthSession session,
    String productId,
    int need,
    DateTime now, {
    required String reason,
    String? refType,
    String? refId,
    String? note,
    String? shiftId,
    bool allowExpired = false,
  }) async {
    if (need <= 0) return [];
    final batches = await (db.select(db.stockBatches)
          ..where(
            (b) =>
                b.productId.equals(productId) &
                b.qtyRemaining.isBiggerThanValue(0),
          ))
        .get();
    final today = DateTime(now.year, now.month, now.day);
    final usable = batches.where((b) {
      if (allowExpired) return true;
      // Treat a present expiryDate as known even if the flag was not set.
      if (b.expiryDate == null) return true;
      return !b.expiryDate!.isBefore(today);
    }).toList()
      ..sort((a, b) {
        final ae = a.expiryDate;
        final be = b.expiryDate;
        if (ae == null && be == null) return a.createdAt.compareTo(b.createdAt);
        if (ae == null) return 1;
        if (be == null) return -1;
        final c = ae.compareTo(be);
        if (c != 0) return c;
        return a.createdAt.compareTo(b.createdAt);
      });

    final takes = <BatchTake>[];
    var remaining = need;
    if (usable.isNotEmpty || batches.isNotEmpty) {
      if (usable.isEmpty && batches.isNotEmpty) {
        throw AuthException('කල් ඉකුත් තොගය', 'Only expired stock available');
      }
      for (final batch in usable) {
        if (remaining <= 0) break;
        final take =
            batch.qtyRemaining < remaining ? batch.qtyRemaining : remaining;
        final cost = StockMath.batchTakeCostCents(
          costCents: batch.costCents,
          qtyPurchased: batch.qtyPurchased,
          takeQty: take,
        );
        await (db.update(db.stockBatches)..where((b) => b.id.equals(batch.id)))
            .write(
          StockBatchesCompanion(qtyRemaining: Value(batch.qtyRemaining - take)),
        );
        takes.add(
          BatchTake(
            batchId: batch.id,
            stockItemId: productId,
            qty: take,
            totalCostCents: cost,
          ),
        );
        remaining -= take;
      }
      if (remaining > 0) {
        throw AuthException('තොගය ප්‍රමාණවත් නැත', 'Insufficient stock');
      }
    }

    final bal = await (db.select(db.stockBalances)
          ..where((b) => b.productId.equals(productId)))
        .getSingleOrNull();
    if (bal == null) {
      throw AuthException('තොගය ප්‍රමාණවත් නැත', 'Insufficient stock');
    }
    int newBal;
    if (batches.isNotEmpty) {
      final left = await (db.select(db.stockBatches)
            ..where((b) => b.productId.equals(productId)))
          .get();
      newBal = left.fold<int>(0, (s, b) => s + b.qtyRemaining);
    } else {
      newBal = bal.quantity - need;
      if (newBal < 0) {
        throw AuthException('තොගය ප්‍රමාණවත් නැත', 'Insufficient stock');
      }
      takes.add(
        BatchTake(
          batchId: null,
          stockItemId: productId,
          qty: need,
          totalCostCents: 0,
        ),
      );
    }
    await (db.update(db.stockBalances)..where((b) => b.productId.equals(productId)))
        .write(
      StockBalancesCompanion(quantity: Value(newBal), updatedAt: Value(now)),
    );
    await db.into(db.stockMovements).insert(
          StockMovementsCompanion.insert(
            id: _uuid.v4(),
            shopId: session.shop.id,
            productId: productId,
            reason: reason,
            deltaQty: -need,
            balanceAfter: newBal,
            refType: Value(refType),
            refId: Value(refId),
            operatorId: session.user.id,
            shiftId: Value(shiftId),
            note: Value(note),
            createdAt: now,
          ),
        );
    return takes;
  }

  Future<String> receivePurchase({
    required AuthSession session,
    required String productId,
    required int packsEntered,
    required int unitsPerPack,
    int costCents = 0,
    String? packId,
    String? supplierId,
    String? supplierName,
    String? batchCode,
    DateTime? expiryDate,
    bool expiryKnown = false,
    String? deliveryRef,
    String? note,
    bool trackUnopenedPacks = true,
    DateTime? receivedAt,
  }) async {
    AuthService(db).requireOwner(session);
    final baseQty = StockMath.packsToBase(packsEntered, unitsPerPack);
    final now = ColomboTime.now();
    final when = receivedAt ?? now;
    final purchaseId = _uuid.v4();
    final batchId = _uuid.v4();
    String? sid = supplierId;
    final known = expiryKnown || expiryDate != null;
    await db.transaction(() async {
      if ((sid ?? '').isEmpty &&
          supplierName != null &&
          supplierName.trim().isNotEmpty) {
        sid = _uuid.v4();
        await db.into(db.suppliers).insert(
              SuppliersCompanion.insert(
                id: sid!,
                shopId: session.shop.id,
                name: supplierName.trim(),
              ),
            );
      }
      await db.into(db.stockPurchases).insert(
            StockPurchasesCompanion.insert(
              id: purchaseId,
              shopId: session.shop.id,
              deviceId: session.device.id,
              operatorId: session.user.id,
              supplierId: Value(sid),
              deliveryRef: Value(deliveryRef),
              purchasedAt: when,
              totalCostCents: Value(costCents),
              note: Value(note),
            ),
          );
      await db.into(db.stockBatches).insert(
            StockBatchesCompanion.insert(
              id: batchId,
              shopId: session.shop.id,
              productId: productId,
              purchaseId: Value(purchaseId),
              packId: Value(packId),
              batchCode: Value(batchCode),
              qtyPurchased: baseQty,
              qtyRemaining: baseQty,
              unitsPerPackSnapshot: Value(unitsPerPack),
              unopenedPacks: Value(trackUnopenedPacks ? packsEntered : null),
              costCents: Value(costCents),
              supplierId: Value(sid),
              purchasedAt: when,
              receivedAt: Value(when),
              expiryDate: Value(expiryDate),
              expiryKnown: Value(known),
              createdAt: now,
            ),
          );
      var bal = await (db.select(db.stockBalances)
            ..where((b) => b.productId.equals(productId)))
          .getSingleOrNull();
      if (bal == null) {
        await db.into(db.stockBalances).insert(
              StockBalancesCompanion.insert(
                productId: productId,
                quantity: 0,
                updatedAt: now,
              ),
            );
        bal = await (db.select(db.stockBalances)
              ..where((b) => b.productId.equals(productId)))
            .getSingle();
      }
      final newBal = bal.quantity + baseQty;
      await (db.update(db.stockBalances)..where((b) => b.productId.equals(productId)))
          .write(
        StockBalancesCompanion(quantity: Value(newBal), updatedAt: Value(now)),
      );
      await db.into(db.stockMovements).insert(
            StockMovementsCompanion.insert(
              id: _uuid.v4(),
              shopId: session.shop.id,
              productId: productId,
              reason: 'receive',
              deltaQty: baseQty,
              balanceAfter: newBal,
              refType: const Value('purchase'),
              refId: Value(purchaseId),
              operatorId: session.user.id,
              note: Value(note),
              createdAt: now,
            ),
          );
      await sync.enqueueInTransaction(
        shopId: session.shop.id,
        deviceId: session.device.id,
        eventType: 'stock_receive',
        payload: {
          'purchaseId': purchaseId,
          'batchId': batchId,
          'productId': productId,
          'baseQty': baseQty,
          'expiry': expiryDate?.toIso8601String(),
        },
      );
    });
    return purchaseId;
  }

  /// Open packages on a tracked batch (does not change base quantity).
  Future<void> openPackage({
    required AuthSession session,
    required String batchId,
    required int packs,
  }) async {
    AuthService(db).requireOwner(session);
    if (packs <= 0) {
      throw AuthException('ප්‍රමාණය වැරදියි', 'Packs must be positive');
    }
    final batch =
        await (db.select(db.stockBatches)..where((b) => b.id.equals(batchId)))
            .getSingle();
    final current = batch.unopenedPacks;
    if (current == null) {
      throw AuthException(
        'නිරවද්‍ය පැකට් නැත',
        'Unopened pack count is not tracked for this batch',
      );
    }
    if (packs > current) {
      throw AuthException('පැකට් ප්‍රමාණවත් නැත', 'Not enough unopened packs');
    }
    final now = ColomboTime.now();
    await (db.update(db.stockBatches)..where((b) => b.id.equals(batchId))).write(
      StockBatchesCompanion(unopenedPacks: Value(current - packs)),
    );
    await db.into(db.stockMovements).insert(
          StockMovementsCompanion.insert(
            id: _uuid.v4(),
            shopId: session.shop.id,
            productId: batch.productId,
            reason: 'adjustment',
            deltaQty: 0,
            balanceAfter: await availableQty(batch.productId, now: now),
            refType: const Value('open_pack'),
            refId: Value(batchId),
            operatorId: session.user.id,
            note: Value('open_pack:$packs'),
            createdAt: now,
          ),
        );
  }

  Future<String> recordWastage({
    required AuthSession session,
    required String productId,
    required int qty,
    required String reason,
    String? note,
    String? shiftId,
    String? saleId,
    bool allowExpired = false,
  }) async {
    if (!session.isOwner && !session.isCashier) {
      throw AuthException('අවසර නැත', 'Not allowed');
    }
    if (qty <= 0) {
      throw AuthException('ප්‍රමාණය වැරදියි', 'Quantity must be positive');
    }
    final id = _uuid.v4();
    final now = ColomboTime.now();
    await db.transaction(() async {
      await _consume(
        session,
        productId,
        qty,
        now,
        reason: 'waste',
        refType: saleId != null ? 'sale' : 'adjustment',
        refId: saleId ?? id,
        note: note,
        shiftId: shiftId,
        allowExpired: allowExpired || reason == 'expired',
      );
      await db.into(db.stockAdjustments).insert(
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
        eventType: 'stock_waste',
        payload: {
          'adjustmentId': id,
          'productId': productId,
          'qty': qty,
          'reason': reason,
          if (saleId != null) 'saleId': saleId,
        },
      );
    });
    return id;
  }

  Future<List<StockBatch>> expiringSoon({int withinDays = 7}) async {
    final now = ColomboTime.now();
    final until = now.add(Duration(days: withinDays));
    final all = await (db.select(db.stockBatches)
          ..where((b) => b.qtyRemaining.isBiggerThanValue(0)))
        .get();
    return all.where((b) {
      if (!b.expiryKnown || b.expiryDate == null) return false;
      return !b.expiryDate!.isBefore(DateTime(now.year, now.month, now.day)) &&
          !b.expiryDate!.isAfter(until);
    }).toList()
      ..sort((a, b) => a.expiryDate!.compareTo(b.expiryDate!));
  }

  Future<List<StockBatch>> expiredBatches() async {
    final now = ColomboTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final all = await (db.select(db.stockBatches)
          ..where((b) => b.qtyRemaining.isBiggerThanValue(0)))
        .get();
    return all
        .where(
          (b) =>
              b.expiryKnown &&
              b.expiryDate != null &&
              b.expiryDate!.isBefore(today),
        )
        .toList();
  }

  Future<int> stockValueCents() async {
    final batches = await (db.select(db.stockBatches)
          ..where((b) => b.qtyRemaining.isBiggerThanValue(0)))
        .get();
    var total = 0;
    for (final b in batches) {
      total += StockMath.batchTakeCostCents(
        costCents: b.costCents,
        qtyPurchased: b.qtyPurchased,
        takeQty: b.qtyRemaining,
      );
    }
    return total;
  }

  Future<Map<String, dynamic>> inventorySummary() async {
    final products = await listStockItems(activeOnly: true);
    final bals = await db.select(db.stockBalances).get();
    final balMap = {for (final b in bals) b.productId: b.quantity};
    var low = 0, soldOut = 0;
    for (final p in products) {
      final q = balMap[p.id] ?? 0;
      if (q <= 0) {
        soldOut++;
      } else if (q <= p.reorderLevel) {
        low++;
      }
    }
    final expiring = await expiringSoon();
    final expired = await expiredBatches();
    final waste = await db.select(db.stockAdjustments).get();
    final wasteQty = waste.fold<int>(0, (s, w) => s + w.qty);
    final valueHint = await stockValueCents();
    return {
      'stockItems': products.length,
      'soldOut': soldOut,
      'lowStock': low,
      'expiringSoon': expiring.length,
      'expired': expired.length,
      'wastageEvents': waste.length,
      'wastageQty': wasteQty,
      'balanceRows': balMap.length,
      'valueHint': valueHint,
    };
  }

  Future<Map<String, int>> profitReport({
    required String shopId,
    required String businessDate,
  }) async {
    final sales = await (db.select(db.sales)
          ..where(
            (s) =>
                s.shopId.equals(shopId) &
                s.businessDate.equals(businessDate) &
                s.status.equals('committed'),
          ))
        .get();
    final refunds = await (db.select(db.sales)
          ..where(
            (s) =>
                s.shopId.equals(shopId) &
                s.businessDate.equals(businessDate) &
                (s.status.equals('refunded') |
                    s.refundOfSaleId.isNotNull()),
          ))
        .get();
    final revenue = sales.fold<int>(0, (s, x) => s + x.totalCents);
    final refundTotal =
        refunds.fold<int>(0, (s, x) => s + x.totalCents.abs());
    final saleIds = sales.map((s) => s.id).toList();
    var cogs = 0;
    if (saleIds.isNotEmpty) {
      final costs = await (db.select(db.saleIngredientCosts)
            ..where((c) => c.saleId.isIn(saleIds)))
          .get();
      cogs = costs.fold<int>(0, (s, c) => s + c.totalCostCents);
    }
    final waste = await (db.select(db.stockAdjustments)
          ..where((a) => a.shopId.equals(shopId)))
        .get();
    final dayWaste = waste.where((w) {
      final d = ColomboTime.businessDate(w.createdAt);
      return d == businessDate;
    });
    var wasteCost = 0;
    for (final w in dayWaste) {
      wasteCost += await costForQtyCents(w.productId, w.qty);
    }
    // Returned stock reverses COGS via negative SaleIngredientCosts on refund sales.
    final refundIds = refunds.map((r) => r.id).toList();
    if (refundIds.isNotEmpty) {
      final returned = await (db.select(db.saleIngredientCosts)
            ..where((c) => c.saleId.isIn(refundIds)))
          .get();
      cogs += returned.fold<int>(0, (s, c) => s + c.totalCostCents);
      if (cogs < 0) cogs = 0;
    }
    final stockValue = await stockValueCents();
    final netRevenue = revenue - refundTotal;
    final gross = StockMath.grossProfitCents(
      revenueCents: netRevenue,
      cogsCents: cogs,
    );
    return {
      'revenueCents': revenue,
      'refundCents': refundTotal,
      'netRevenueCents': netRevenue,
      'cogsCents': cogs,
      'grossProfitCents': gross,
      'wasteCostCents': wasteCost,
      'stockValueCents': stockValue,
    };
  }

  Future<void> setRecipe({
    required AuthSession session,
    required String sellableProductId,
    String? variantId,
    required List<RecipeLine> lines,
  }) async {
    if (!session.isOwner && !session.isCashier) {
      throw AuthException('අවසර නැත', 'Not allowed');
    }
    await db.transaction(() async {
      if (variantId != null) {
        await (db.delete(db.recipeIngredients)
              ..where((r) => r.variantId.equals(variantId)))
            .go();
      } else {
        await (db.delete(db.recipeIngredients)
              ..where(
                (r) =>
                    r.sellableProductId.equals(sellableProductId) &
                    r.variantId.isNull(),
              ))
            .go();
      }
      var order = 0;
      for (final line in lines) {
        if (line.qtyInBaseUnit <= 0) continue;
        if (line.isUnresolved &&
            (line.placeholderName == null ||
                line.placeholderName!.trim().isEmpty)) {
          throw AuthException(
            'අමුද්‍රව්‍ය නම අවශ්‍යයි',
            'Placeholder ingredient name required',
          );
        }
        await db.into(db.recipeIngredients).insert(
              RecipeIngredientsCompanion.insert(
                id: _uuid.v4(),
                shopId: session.shop.id,
                variantId: Value(variantId),
                sellableProductId: sellableProductId,
                stockItemId: Value(
                  line.isUnresolved ? null : line.stockItemId,
                ),
                placeholderName: Value(line.placeholderName),
                placeholderUnit: Value(line.placeholderUnit),
                qtyInBaseUnit: line.qtyInBaseUnit,
                sortOrder: Value(line.sortOrder != 0 ? line.sortOrder : order),
                note: Value(line.note),
              ),
            );
        order++;
      }
      await sync.enqueueInTransaction(
        shopId: session.shop.id,
        deviceId: session.device.id,
        eventType: 'recipe_set',
        payload: {
          'sellableProductId': sellableProductId,
          'variantId': variantId,
          'lines': [
            for (final l in lines)
              {
                'stockItemId': l.stockItemId,
                'placeholderName': l.placeholderName,
                'qty': l.qtyInBaseUnit,
              },
          ],
        },
      );
    });
  }

  Future<void> linkUnresolvedIngredient({
    required AuthSession session,
    required String recipeIngredientId,
    required String stockItemId,
  }) async {
    if (!session.isOwner && !session.isCashier) {
      throw AuthException('අවසර නැත', 'Not allowed');
    }
    await (db.update(db.recipeIngredients)
          ..where((r) => r.id.equals(recipeIngredientId)))
        .write(
      RecipeIngredientsCompanion(
        stockItemId: Value(stockItemId),
        placeholderName: const Value(null),
        placeholderUnit: const Value(null),
      ),
    );
  }
}
