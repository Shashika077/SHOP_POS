import 'dart:math' as math;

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

typedef RecipeOrderLine = ({
  Product product,
  List<RecipeLine> recipe,
  int quantity,
});

class SellableAvailability {
  final SellableAvailabilityStatus status;
  final List<String> detailsEn;
  final List<String> detailsSi;
  final Map<String, int> requiredByItem;
  final Map<String, int> availableByItem;

  const SellableAvailability({
    required this.status,
    this.detailsEn = const [],
    this.detailsSi = const [],
    this.requiredByItem = const {},
    this.availableByItem = const {},
  });

  bool get canSell => status == SellableAvailabilityStatus.ready;

  /// Complete orders that fit. A one-serving order gives the number of servings.
  int? get maxQuantity => maxQuantityAfter(const {});

  /// Deduct reservations from the same stock even if another product uses it.
  /// Untracked items have no stock limit.
  int? maxQuantityAfter(Map<String, int> reserved) {
    if (!canSell) return 0;
    int? limit;
    for (final e in requiredByItem.entries) {
      final left = (availableByItem[e.key] ?? 0) - (reserved[e.key] ?? 0);
      final portions = math.max(0, left ~/ e.value);
      limit = limit == null ? portions : math.min(limit, portions);
    }
    return limit;
  }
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

  // Older shops also sell some stock directly (buns, drinks, juice). All
  // sellables have a balance row, even prepared products with no own stock.
  Expression<bool> _holdsStock($ProductsTable p) {
    final ingredients = db.recipeIngredients;
    final legacy = db.recipes;
    final balances = db.stockBalances;
    final batches = db.stockBatches;
    return p.kind.equals('stock') | p.isSellable.equals(false) |
        p.id.isInQuery(db.selectOnly(ingredients)
          ..addColumns([ingredients.sellableProductId])
          ..where(ingredients.stockItemId.equalsExp(ingredients.sellableProductId))) |
        p.id.isInQuery(db.selectOnly(legacy)
          ..addColumns([legacy.sellableProductId])
          ..where(legacy.ingredientProductId.equalsExp(legacy.sellableProductId))) |
        p.id.isInQuery(db.selectOnly(balances)
          ..addColumns([balances.productId])
          ..where(balances.quantity.isBiggerThanValue(0))) |
        p.id.isInQuery(db.selectOnly(batches)..addColumns([batches.productId]));
  }

  Future<List<Product>> listStockItems({bool activeOnly = true}) async {
    final q = db.select(db.products)..where(_holdsStock);
    if (activeOnly) q.where((p) => p.isActive.equals(true));
    final rows = await q.get();
    rows.sort((a, b) => a.nameEn.compareTo(b.nameEn));
    return rows;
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
      final result = await sellableStatus(product: p);
      if (result.status == SellableAvailabilityStatus.missingIngredient) {
        out.add(p);
      }
    }
    return out;
  }

  Future<bool> usesLegacyScoops(Product product) async {
    if (product.category != 'ice_cream' ||
        (product.sku != 'scoop_single' && product.sku != 'scoop_double')) {
      return false;
    }
    final fixed = await (db.select(db.recipeIngredients)
          ..where((r) =>
              r.sellableProductId.equals(product.id) & r.variantId.isNull())
          ..limit(1))
        .getSingleOrNull();
    return fixed == null;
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
      final variant = await (db.select(db.productVariants)
            ..where((v) =>
                v.id.equals(variantId) &
                v.sellableProductId.equals(product.id) &
                v.isActive.equals(true)))
          .getSingleOrNull();
      if (variant == null) return [];
      final lines = await (db.select(db.recipeIngredients)
            ..where((r) => r.variantId.equals(variantId) &
                r.sellableProductId.equals(product.id)))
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

    if (product.category == 'ice_cream' &&
        (product.sku == 'scoop_single' || product.sku == 'scoop_double')) {
      final flavours = flavourProductIds.isEmpty
          ? await _legacyDefaultFlavour(product.id)
          : flavourProductIds;
      if (flavours.isEmpty) return [];
      final matching = await (db.select(db.products)
            ..where((p) =>
                p.id.isIn(flavours) &
                p.category.equals('ice_cream') &
                p.baseUnit.equals('g') &
                p.isSellable.equals(false)))
          .get();
      if (matching.length != flavours.toSet().length) return [];
      final scoopCfg = await (db.select(db.scoopConfigs)
            ..where((c) => c.productId.equals(flavours.first)))
          .getSingleOrNull();
      final grams = scoopCfg?.scoopGrams ?? 60;
      final ded = StockMath.scoopDeduction(
        scoopGrams: grams,
        flavourIds: flavours,
        scoopCount: product.sku == 'scoop_double' ? 2 : 1,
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
        product.isSellable && product.trackStock) {
      final direct = await (db.select(db.products)
            ..where((p) => p.id.equals(product.id) & _holdsStock(p)))
          .getSingleOrNull();
      if (direct != null) {
        return [RecipeLine(stockItemId: product.id, qtyInBaseUnit: 1)];
      }
    }

    return [];
  }

  Future<List<String>> _legacyDefaultFlavour(String sellableId) async {
    final recipes = await (db.select(db.recipes)
          ..where((r) => r.sellableProductId.equals(sellableId)))
        .get();
    if (recipes.isEmpty) return [];
    return [recipes.first.ingredientProductId];
  }

  Future<int> availableQty(String productId, {DateTime? now}) async {
    final quantities = await availableQuantities([productId], now: now);
    return quantities[productId] ?? 0;
  }

  /// The balance also includes stock recorded before batches were introduced.
  /// Exclude expired stock from that total, even if expiryKnown was never set.
  Future<Map<String, int>> availableQuantities(
    Iterable<String> productIds, {
    DateTime? now,
  }) async {
    final ids = productIds.toSet();
    if (ids.isEmpty) return {};
    final at = now ?? ColomboTime.now();
    final today = DateTime(at.year, at.month, at.day);
    final balances = await (db.select(db.stockBalances)
          ..where((b) => b.productId.isIn(ids)))
        .get();
    final expired = await (db.select(db.stockBatches)
          ..where((b) =>
              b.productId.isIn(ids) &
              b.qtyRemaining.isBiggerThanValue(0) &
              b.expiryDate.isSmallerThanValue(today)))
        .get();
    final result = {for (final id in ids) id: 0};
    for (final b in balances) {
      result[b.productId] = math.max(0, b.quantity);
    }
    for (final b in expired) {
      result[b.productId] = math.max(0, result[b.productId]! - b.qtyRemaining);
    }
    return result;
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
    return checkRecipes(
      [(product: product, recipe: recipe, quantity: quantity)],
      shopId: product.shopId,
    );
  }

  /// Check the entire order at once. Multiple recipes and repeated rows in
  /// one recipe can draw on the same item, e.g. the last three cones.
  Future<SellableAvailability> checkRecipes(
    List<RecipeOrderLine> lines, {
    required String shopId,
    DateTime? now,
  }) async {
    final missingEn = <String>[];
    final missingSi = <String>[];
    final needs = <String, int>{};
    final ids = lines.map((line) => line.product.id).toSet();
    final sellables = await (db.select(db.products)
          ..where((p) => p.id.isIn(ids) &
              p.shopId.equals(shopId) &
              p.isActive.equals(true) &
              p.isSellable.equals(true)))
        .get();
    final current = {for (final p in sellables) p.id: p};
    for (final line in lines) {
      final p = current[line.product.id];
      if (p == null || line.quantity <= 0) {
        missingEn.add('Check the item and quantity for ${line.product.nameEn}');
        missingSi.add('${line.product.nameSi} අයිතමය සහ ප්‍රමාණය පරීක්ෂා කරන්න');
        continue;
      }
      if (p.trackStock && line.recipe.isEmpty) {
        missingEn.add('Choose stock items for ${p.nameEn} before selling');
        missingSi.add('${p.nameSi} විකිණීමට පෙර තොග අයිතම තෝරන්න');
      }
      for (final part in line.recipe) {
        if (part.isUnresolved) {
          final name = part.placeholderName ?? p.nameEn;
          missingEn.add('Link $name to a stock item');
          missingSi.add('$name තොග අයිතමයකට සම්බන්ධ කරන්න');
          continue;
        }
        final id = part.stockItemId!;
        final required = needs[id] ?? 0;
        if (part.qtyInBaseUnit <= 0 ||
            part.qtyInBaseUnit > (0x7fffffffffffffff - required) ~/ line.quantity) {
          missingEn.add('Check the quantity for ${p.nameEn}');
          missingSi.add('${p.nameSi} ප්‍රමාණය පරීක්ෂා කරන්න');
          continue;
        }
        needs[id] = required + part.qtyInBaseUnit * line.quantity;
      }
    }
    final rows = await (db.select(db.products)
          ..where((p) => p.id.isIn(needs.keys) &
              p.shopId.equals(shopId) & _holdsStock(p)))
        .get();
    final stock = {for (final p in rows) p.id: p};
    final available = await availableQuantities(needs.keys, now: now);
    final shortEn = <String>[];
    final shortSi = <String>[];
    for (final e in needs.entries) {
      final p = stock[e.key];
      if (p == null || !p.isActive) {
        missingEn.add(p == null
            ? 'A stock item is missing. Check the recipe.'
            : '${p.nameEn} is inactive. Check the recipe.');
        missingSi.add(p == null
            ? 'තොග අයිතමයක් නැත. වට්ටෝරුව පරීක්ෂා කරන්න.'
            : '${p.nameSi} අක්‍රියයි. වට්ටෝරුව පරීක්ෂා කරන්න.');
        continue;
      }
      final have = available[e.key] ?? 0;
      if (have < e.value) {
        final unit = p.baseUnit == 'piece' ? '' : ' ${p.baseUnit}';
        shortEn.add('${p.nameEn} needs ${e.value}$unit, only $have$unit left');
        shortSi.add('${p.nameSi} ${e.value}$unit අවශ්‍යයි, ඉතිරි $have$unit පමණයි');
      }
    }
    return SellableAvailability(
      status: missingEn.isNotEmpty
          ? SellableAvailabilityStatus.missingIngredient
          : shortEn.isNotEmpty
              ? SellableAvailabilityStatus.insufficientStock
              : SellableAvailabilityStatus.ready,
      detailsEn: [...missingEn, ...shortEn],
      detailsSi: [...missingSi, ...shortSi],
      requiredByItem: needs,
      availableByItem: available,
    );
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
    String? shiftId,
  }) async {
    if (saleQuantity <= 0) {
      throw AuthException('ප්‍රමාණය වැරදියි', 'Quantity must be positive');
    }
    final needs = <String, int>{};
    for (final line in recipe) {
      if (line.isUnresolved) {
        throw AuthException(
          'අමුද්‍රව්‍ය නැත',
          'Unresolved ingredient: ${line.placeholderName ?? "unknown"}',
        );
      }
      if (line.qtyInBaseUnit <= 0) {
        throw AuthException('ප්‍රමාණය වැරදියි', 'Quantity must be positive');
      }
      final id = line.stockItemId!;
      needs[id] = (needs[id] ?? 0) + line.qtyInBaseUnit * saleQuantity;
    }
    final takes = <BatchTake>[];
    for (final e in needs.entries) {
      takes.addAll(await _consume(
          session,
          e.key,
          e.value,
          now,
          refType: 'sale',
          refId: saleId,
          reason: 'sale',
          shiftId: shiftId,
        ));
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

    final bal = await (db.select(db.stockBalances)
          ..where((b) => b.productId.equals(productId)))
        .getSingleOrNull();
    final batchTotal = batches.fold<int>(0, (s, b) => s + b.qtyRemaining);
    final usableTotal = usable.fold<int>(0, (s, b) => s + b.qtyRemaining);
    final expired = batchTotal - usableTotal;
    if (bal == null || bal.quantity - expired < need) {
      throw AuthException('තොගය ප්‍රමාණවත් නැත', 'Insufficient stock');
    }

    final takes = <BatchTake>[];
    var remaining = need;
    for (final batch in usable) {
      if (remaining == 0) break;
      final take = math.min(batch.qtyRemaining, remaining);
      final left = batch.qtyRemaining - take;
      final cost = StockMath.batchTakeCostCents(
        costCents: batch.costCents,
        qtyPurchased: batch.qtyPurchased,
        takeQty: take,
      );
      final unopened = batch.unopenedPacks;
      await (db.update(db.stockBatches)..where((b) => b.id.equals(batch.id)))
          .write(StockBatchesCompanion(
        qtyRemaining: Value(left),
        // Use open packs first. A partially used tub cannot count as sealed.
        unopenedPacks: unopened == null
            ? const Value.absent()
            : Value(math.min(unopened,
                StockMath.equivalentPacks(left, batch.unitsPerPackSnapshot))),
      ));
      takes.add(BatchTake(
        batchId: batch.id,
        stockItemId: productId,
        qty: take,
        totalCostCents: cost,
      ));
      remaining -= take;
    }
    // Stock from older releases and some manual adjustments has no batch.
    // Preserve this part of the balance when newer deliveries are present.
    if (remaining > 0) {
      takes.add(BatchTake(
        batchId: null,
        stockItemId: productId,
        qty: remaining,
        totalCostCents: 0,
      ));
    }
    final newBal = bal.quantity - need;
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
    if (packsEntered <= 0 || unitsPerPack <= 0 || costCents < 0 ||
        unitsPerPack > 0x7fffffffffffffff ~/ packsEntered) {
      throw AuthException('ප්‍රමාණය හෝ මිල වැරදියි', 'Check the pack size, quantity and cost');
    }
    final baseQty = StockMath.packsToBase(packsEntered, unitsPerPack);
    final now = ColomboTime.now();
    final when = receivedAt ?? now;
    final purchaseId = _uuid.v4();
    final batchId = _uuid.v4();
    String? sid = supplierId;
    final known = expiryKnown || expiryDate != null;
    await db.transaction(() async {
      await _requireStockItems(session, {productId});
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
          'batchCode': batchCode,
          'costCents': costCents,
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
          'saleId': ?saleId,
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
      if (b.expiryDate == null) return false;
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
    final balMap = await availableQuantities(products.map((p) => p.id));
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

  Future<void> _requireStockItems(AuthSession session, Set<String> ids) async {
    if (ids.isEmpty) return;
    final stock = await (db.select(db.products)
          ..where((p) => p.id.isIn(ids) &
              p.shopId.equals(session.shop.id) &
              p.isActive.equals(true) &
              _holdsStock(p)))
        .get();
    if (stock.length != ids.length) {
      throw AuthException(
        'සක්‍රිය තොග අයිතමයක් තෝරන්න',
        'Choose an active inventory item',
      );
    }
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
    if (lines.isEmpty || lines.any((line) => line.qtyInBaseUnit <= 0)) {
      throw AuthException(
        'තොග අයිතම සහ ප්‍රමාණ ඇතුළත් කරන්න',
        'Add at least one stock item and enter a positive amount for each',
      );
    }
    await db.transaction(() async {
      final product = await (db.select(db.products)
            ..where((p) => p.id.equals(sellableProductId) &
                p.shopId.equals(session.shop.id) & p.isSellable.equals(true)))
          .getSingleOrNull();
      if (product == null) {
        throw AuthException('විකුණුම් අයිතමයක් තෝරන්න', 'Choose a selling item');
      }
      await _requireStockItems(session, {
        for (final line in lines) if (!line.isUnresolved) line.stockItemId!,
      });
      if (variantId != null) {
        final variants = await variantsFor(sellableProductId);
        if (!variants.any((variant) => variant.id == variantId)) {
          throw AuthException('වර්ගය වැරදියි', 'Choose a variant of this item');
        }
        await (db.delete(db.recipeIngredients)
              ..where((r) => r.variantId.equals(variantId) &
                  r.sellableProductId.equals(sellableProductId)))
            .go();
      } else {
        await (db.delete(db.recipeIngredients)
              ..where(
                (r) =>
                    r.sellableProductId.equals(sellableProductId) &
                    r.variantId.isNull(),
              ))
            .go();
        // Drop legacy scoop rows so sales use only this fixed recipe.
        await (db.delete(db.recipes)
              ..where((r) => r.sellableProductId.equals(sellableProductId)))
            .go();
      }
      var order = 0;
      for (final line in lines) {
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
    await _requireStockItems(session, {stockItemId});
    await (db.update(db.recipeIngredients)
          ..where((r) => r.id.equals(recipeIngredientId) &
              r.shopId.equals(session.shop.id) & r.stockItemId.isNull()))
        .write(
      RecipeIngredientsCompanion(
        stockItemId: Value(stockItemId),
        placeholderName: const Value(null),
        placeholderUnit: const Value(null),
      ),
    );
  }
}
