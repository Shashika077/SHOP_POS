import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../core/colombo_time.dart';
import '../core/money.dart';
import '../core/stock_math.dart';
import '../data/db/app_database.dart';
import 'auth_service.dart';
import 'inventory_service.dart';
import 'sync_queue.dart';

const _uuid = Uuid();

class CartItem {
  final Product product;
  final Pack? pack;
  final ProductVariant? variant;
  int quantity;
  final List<String> flavourProductIds; // for scoops
  final int scoopCount; // 1 or 2

  CartItem({
    required this.product,
    this.pack,
    this.variant,
    this.quantity = 1,
    this.flavourProductIds = const [],
    this.scoopCount = 0,
  });

  int get unitPriceCents =>
      variant?.sellingPriceCents ?? pack?.sellingPriceCents ?? 0;
  int get lineTotalCents => unitPriceCents * quantity;
}

class SalesService {
  final AppDatabase db;
  final SyncQueue sync;
  late final InventoryService inventory;
  SalesService(this.db, this.sync) : inventory = InventoryService(db, sync);

  static String cartFingerprint(List<CartItem> items) {
    final parts = [
      for (final i in items)
        [
          i.product.id,
          '${i.quantity}',
          '${i.unitPriceCents}',
          '${i.scoopCount}',
          i.flavourProductIds.join(','),
          i.variant?.id ?? '',
          i.pack?.id ?? '',
        ].join(':'),
    ]..sort();
    return parts.join('|');
  }

  Future<String> _nextBillNumber(String shopId) async {
    final key = 'bill_seq_$shopId';
    final meta = await (db.select(db.appMeta)..where((m) => m.key.equals(key)))
        .getSingleOrNull();
    final next = (int.tryParse(meta?.value ?? '1000') ?? 1000) + 1;
    if (meta == null) {
      await db.into(db.appMeta).insert(
            AppMetaCompanion.insert(key: key, value: '$next'),
          );
    } else {
      await (db.update(db.appMeta)..where((m) => m.key.equals(key))).write(
            AppMetaCompanion(value: Value('$next')),
          );
    }
    return 'CS-$next';
  }

  static List<CartItem> _snapshot(List<CartItem> items) => [
    for (final i in items)
      CartItem(
        product: i.product,
        pack: i.pack,
        variant: i.variant,
        quantity: i.quantity,
        flavourProductIds: List.unmodifiable(i.flavourProductIds),
        scoopCount: i.scoopCount,
      ),
  ];

  Future<SellableAvailability> validateCartItem(CartItem item) =>
      validateCart([item]);

  Future<SellableAvailability> validateCart(List<CartItem> items) async {
    if (items.isEmpty) {
      return const SellableAvailability(status: SellableAvailabilityStatus.ready);
    }
    final order = await _prepareCart(_snapshot(items), items.first.product.shopId);
    return order.status;
  }

  Future<({List<RecipeOrderLine> lines, SellableAvailability status})> _prepareCart(
    List<CartItem> items,
    String shopId, {
    DateTime? now,
  }) async {
    final lines = <RecipeOrderLine>[];
    for (final item in items) {
      final recipe = await inventory.resolveRecipe(
        product: item.product,
        variantId: item.variant?.id,
        flavourProductIds: item.flavourProductIds,
        scoopCount: item.scoopCount,
        allowEmpty: true,
      );
      lines.add((product: item.product, recipe: recipe, quantity: item.quantity));
    }
    final status = await inventory.checkRecipes(lines, shopId: shopId, now: now);
    return (lines: lines, status: status);
  }

  Future<Sale> checkout({
    required AuthSession session,
    required String shiftId,
    required List<CartItem> items,
    required String paymentType,
    required int tenderedCents,
    bool qrConfirmed = false,
    String? forcedSaleId,
  }) async {
    if (items.isEmpty) {
      throw AuthException('බඩු නැත', 'Empty cart');
    }
    if (paymentType == 'qr' && !qrConfirmed) {
      throw AuthException('QR ගෙවීම තහවුරු කරන්න', 'Confirm QR payment');
    }

    // The UI can edit the cart while SQLite is awaiting I/O.
    final cart = _snapshot(items);
    final total = cart.fold<int>(0, (s, i) => s + i.lineTotalCents);
    if (paymentType == 'cash' && tenderedCents < total) {
      throw AuthException('මුදල් ප්‍රමාණවත් නැත', 'Insufficient tender');
    }
    final change = paymentType == 'cash' ? tenderedCents - total : 0;
    final saleId = forcedSaleId ?? _uuid.v4();
    final fingerprint = cartFingerprint(cart);
    final now = ColomboTime.now();

    // Check the sale ID first, then validate and deduct the very same recipes
    // within one transaction. A retry can succeed even after the last portion.
    await db.transaction(() async {
      final existing = await (db.select(db.sales)
            ..where((s) => s.id.equals(saleId)))
          .getSingleOrNull();
      if (existing != null) {
        final fpMeta = await (db.select(db.appMeta)
              ..where((m) => m.key.equals('sale_fp_$saleId')))
            .getSingleOrNull();
        if (existing.shopId != session.shop.id ||
            (fpMeta != null && fpMeta.value != fingerprint)) {
          throw AuthException(
            'විකුණුම් ID භාවිතයේ',
            'Sale ID already used for a different order',
          );
        }
        return; // race-safe idempotent
      }

      final order = await _prepareCart(cart, session.shop.id, now: now);
      if (!order.status.canSell) {
        throw AuthException(
          order.status.detailsSi.join('\n'),
          order.status.detailsEn.join('\n'),
        );
      }
      final bill = await _nextBillNumber(session.shop.id);
      await db.into(db.sales).insert(
            SalesCompanion.insert(
              id: saleId,
              shopId: session.shop.id,
              deviceId: session.device.id,
              shiftId: shiftId,
              billNumber: bill,
              cashierId: session.user.id,
              createdAt: now,
              businessDate: ColomboTime.businessDate(now),
              totalCents: total,
              paymentType: paymentType,
              tenderedCents: Value(tenderedCents),
              changeCents: Value(change),
              qrConfirmed: Value(qrConfirmed),
            ),
          );
      await db.into(db.appMeta).insert(
            AppMetaCompanion.insert(key: 'sale_fp_$saleId', value: fingerprint),
          );

      final allTakes = <BatchTake>[];
      for (final (index, item) in cart.indexed) {
        final recipe = order.lines[index].recipe;
        final lineId = _uuid.v4();
        var deducted = 0;
        final takes = <BatchTake>[];
        if (recipe.isNotEmpty) {
          takes.addAll(
            await inventory.deductForSale(
              session: session,
              recipe: recipe,
              saleQuantity: item.quantity,
              saleId: saleId,
              shiftId: shiftId,
              now: now,
            ),
          );
          deducted = takes.fold<int>(0, (s, t) => s + t.qty);
          allTakes.addAll(takes);
        }

        await db.into(db.saleLines).insert(
              SaleLinesCompanion.insert(
                id: lineId,
                saleId: saleId,
                productId: item.product.id,
                packId: Value(item.pack?.id),
                nameSnapshot: item.product.nameSi,
                quantity: item.quantity,
                unit: item.product.baseUnit.isNotEmpty
                    ? item.product.baseUnit
                    : item.product.stockUnit,
                unitPriceCents: item.unitPriceCents,
                lineTotalCents: item.lineTotalCents,
                deductedBaseQty: Value(deducted),
                metaJson: Value(
                  jsonEncode({
                    'flavours': item.flavourProductIds,
                    'scoopCount': item.scoopCount,
                    'variantId': item.variant?.id,
                    'variantName': item.variant?.nameEn,
                    'fingerprint': fingerprint,
                    'recipe': [
                      for (final r in recipe)
                        {
                          'stockItemId': r.stockItemId,
                          'qty': r.qtyInBaseUnit * item.quantity,
                          'placeholder': r.placeholderName,
                        },
                    ],
                  }),
                ),
              ),
            );

        for (final take in takes) {
          await db.into(db.saleIngredientCosts).insert(
                SaleIngredientCostsCompanion.insert(
                  id: _uuid.v4(),
                  saleId: saleId,
                  saleLineId: lineId,
                  stockItemId: take.stockItemId,
                  batchId: Value(take.batchId),
                  qty: take.qty,
                  totalCostCents: take.totalCostCents,
                  createdAt: now,
                ),
              );
        }
      }

      await db.into(db.cashMovements).insert(
            CashMovementsCompanion.insert(
              id: _uuid.v4(),
              shopId: session.shop.id,
              shiftId: shiftId,
              type: paymentType == 'cash' ? 'sale' : 'sale_qr',
              amountCents: total,
              operatorId: session.user.id,
              createdAt: now,
            ),
          );

      final linePayload = <Map<String, dynamic>>[];
      for (final item in cart) {
        linePayload.add({
          'productId': item.product.id,
          'sku': item.product.sku,
          'quantity': item.quantity,
          'unitPriceCents': item.unitPriceCents,
          'lineTotalCents': item.lineTotalCents,
        });
      }
      final businessDate = ColomboTime.businessDate(now);
      await sync.enqueueInTransaction(
        shopId: session.shop.id,
        deviceId: session.device.id,
        eventType: 'sale',
        payload: {
          'saleId': saleId,
          'billNumber': bill,
          'totalCents': total,
          'paymentType': paymentType,
          'businessDate': businessDate,
          'fingerprint': fingerprint,
          'lines': linePayload,
          'stockDeductions': [
            for (final take in allTakes)
              {
                'productId': take.stockItemId,
                'qty': take.qty,
                'batchId': take.batchId,
              },
          ],
        },
      );
    });

    return (db.select(db.sales)..where((s) => s.id.equals(saleId))).getSingle();
  }

  /// Refund money; stock returns are optional and batch-aware via original COGS rows.
  Future<String> refund({
    required AuthSession session,
    required String originalSaleId,
    required int refundCents,
    required String shiftId,
    Map<String, int> returnToStockQty = const {},
    String? refundOperationId,
    /// When true, restore even into expired batches (they stay non-saleable via FEFO).
    bool allowExpiredReturns = true,
  }) async {
    AuthService(db).requireOwner(session);
    if (refundCents <= 0) {
      throw AuthException('ආපසු මුදල වැරදියි', 'Refund amount must be positive');
    }
    return db.transaction(() async {
    final original = await (db.select(db.sales)
          ..where((s) => s.id.equals(originalSaleId)))
        .getSingle();
    if (original.status == 'refunded' && original.refundOfSaleId != null) {
      throw AuthException('වලංගු විකුණුමක් නැත', 'Cannot refund a refund');
    }
    final opId = refundOperationId ?? _uuid.v4();
    final now = ColomboTime.now();

    // Idempotent: same operation ID returns existing refund.
    final priorRefund = await (db.select(db.sales)
          ..where((s) => s.id.equals(opId)))
        .getSingleOrNull();
    if (priorRefund != null) {
      if (priorRefund.refundOfSaleId != originalSaleId) {
        throw AuthException(
          'Refund ID භාවිතයේ',
          'Refund ID already used for a different sale',
        );
      }
      return priorRefund.id;
    }

    final priorRefunds = await (db.select(db.sales)
          ..where((s) => s.refundOfSaleId.equals(originalSaleId)))
        .get();
    final alreadyRefunded =
        priorRefunds.fold<int>(0, (s, r) => s + r.totalCents.abs());
    if (alreadyRefunded + refundCents > original.totalCents) {
      throw AuthException(
        'ආපසු මුදල වැඩියි',
        'Refund exceeds original sale amount',
      );
    }

    final originalCosts = await (db.select(db.saleIngredientCosts)
          ..where((c) => c.saleId.equals(originalSaleId)))
        .get();
    final consumedByItem = <String, int>{};
    for (final c in originalCosts) {
      consumedByItem[c.stockItemId] =
          (consumedByItem[c.stockItemId] ?? 0) + c.qty;
    }

    // Prior returns for this sale (positive restore movements / refund COGS abs).
    final priorReturnQty = <String, int>{};
    final priorReturnsByBatch = <String, int>{};
    for (final r in priorRefunds) {
      final costs = await (db.select(db.saleIngredientCosts)
            ..where((c) => c.saleId.equals(r.id)))
          .get();
      for (final c in costs) {
        // Refund cost rows store negative cost and positive qty returned.
        priorReturnQty[c.stockItemId] =
            (priorReturnQty[c.stockItemId] ?? 0) + c.qty;
        final batch = c.batchId;
        if (batch != null) {
          priorReturnsByBatch[batch] = (priorReturnsByBatch[batch] ?? 0) + c.qty;
        }
      }
    }

    for (final e in returnToStockQty.entries) {
      if (e.value < 0) {
        throw AuthException('ප්‍රමාණය වැරදියි', 'Return quantity must be >= 0');
      }
      if (e.value == 0) continue;
      final consumed = consumedByItem[e.key] ?? 0;
      final already = priorReturnQty[e.key] ?? 0;
      if (already + e.value > consumed) {
        throw AuthException(
          'ආපසු තොගය වැඩියි',
          'Cannot return more than sold for ${e.key}',
        );
      }
    }

      await db.into(db.sales).insert(
            SalesCompanion.insert(
              id: opId,
              shopId: session.shop.id,
              deviceId: session.device.id,
              shiftId: shiftId,
              billNumber: 'R-${original.billNumber}',
              cashierId: session.user.id,
              createdAt: now,
              businessDate: ColomboTime.businessDate(now),
              totalCents: -refundCents,
              paymentType: original.paymentType,
              status: const Value('refunded'),
              refundOfSaleId: Value(originalSaleId),
            ),
          );

      if (original.paymentType == 'cash') {
        await db.into(db.cashMovements).insert(
              CashMovementsCompanion.insert(
                id: _uuid.v4(),
                shopId: session.shop.id,
                shiftId: shiftId,
                type: 'refund',
                amountCents: refundCents,
                operatorId: session.user.id,
                authorizedBy: Value(session.user.id),
                createdAt: now,
              ),
            );
      }

      // Restore stock against original batch takes (reverse order).
      final restored = <Map<String, Object?>>[];
      for (final e in returnToStockQty.entries) {
        var remaining = e.value;
        if (remaining <= 0) continue;
        final takes = originalCosts
            .where((c) => c.stockItemId == e.key && c.batchId != null)
            .toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        // Also handle flat (no batch) takes.
        final flatTakes = originalCosts
            .where((c) => c.stockItemId == e.key && c.batchId == null)
            .toList();

        for (final take in takes) {
          if (remaining <= 0) break;
          // Two products can consume the same batch. Allocate a previous
          // return only once across their takes, not once per order line.
          final batchId = take.batchId!;
          final already = priorReturnsByBatch[batchId] ?? 0;
          final skipped = already < take.qty ? already : take.qty;
          priorReturnsByBatch[batchId] = already - skipped;
          final available = take.qty - skipped;
          if (available <= 0) continue;
          final give = remaining < available ? remaining : available;
          final batch = await (db.select(db.stockBatches)
                ..where((b) => b.id.equals(take.batchId!)))
              .getSingle();
          final expired = batch.expiryDate != null &&
              batch.expiryDate!.isBefore(
                DateTime(now.year, now.month, now.day),
              );
          if (expired && !allowExpiredReturns) {
            throw AuthException(
              'කල් ඉකුත් ආපසු',
              'Expired returns are not allowed for this refund',
            );
          }
          final portionCost = take.qty <= 0
              ? 0
              : -StockMath.pooledQtyCostCents(
                  remainingValueCents: take.totalCostCents,
                  remainingQty: take.qty,
                  needQty: give,
                );
          await inventory.restoreToBatch(
            session: session,
            batchId: take.batchId!,
            qty: give,
            now: now,
            reason: 'refund_return',
            refType: 'refund',
            refId: opId,
            shiftId: shiftId,
            note: expired
                ? 'expired_return:non_saleable'
                : 'refund_return:${take.id}',
          );
          await db.into(db.saleIngredientCosts).insert(
                SaleIngredientCostsCompanion.insert(
                  id: _uuid.v4(),
                  saleId: opId,
                  saleLineId: take.saleLineId,
                  stockItemId: take.stockItemId,
                  batchId: Value(take.batchId),
                  qty: give,
                  totalCostCents: portionCost,
                  createdAt: now,
                ),
              );
          restored.add({'productId': e.key, 'qty': give, 'batchId': batchId});
          remaining -= give;
        }

        if (remaining > 0 && flatTakes.isNotEmpty) {
          // Flat balance restore (legacy / no-batch sales).
          final bal = await (db.select(db.stockBalances)
                ..where((b) => b.productId.equals(e.key)))
              .getSingle();
          final newBal = bal.quantity + remaining;
          await (db.update(db.stockBalances)
                ..where((b) => b.productId.equals(e.key)))
              .write(
            StockBalancesCompanion(
              quantity: Value(newBal),
              updatedAt: Value(now),
            ),
          );
          await db.into(db.stockMovements).insert(
                StockMovementsCompanion.insert(
                  id: _uuid.v4(),
                  shopId: session.shop.id,
                  productId: e.key,
                  reason: 'refund_return',
                  deltaQty: remaining,
                  balanceAfter: newBal,
                  refType: const Value('refund'),
                  refId: Value(opId),
                  operatorId: session.user.id,
                  shiftId: Value(shiftId),
                  note: const Value('flat_refund_return'),
                  createdAt: now,
                ),
              );
          final flatCost = flatTakes.fold<int>(0, (s, c) => s + c.totalCostCents);
          final flatQty = flatTakes.fold<int>(0, (s, c) => s + c.qty);
          final portion = flatQty <= 0
              ? 0
              : -StockMath.pooledQtyCostCents(
                  remainingValueCents: flatCost,
                  remainingQty: flatQty,
                  needQty: remaining,
                );
          await db.into(db.saleIngredientCosts).insert(
                SaleIngredientCostsCompanion.insert(
                  id: _uuid.v4(),
                  saleId: opId,
                  saleLineId: flatTakes.first.saleLineId,
                  stockItemId: e.key,
                  batchId: const Value(null),
                  qty: remaining,
                  totalCostCents: portion,
                  createdAt: now,
                ),
              );
          restored.add({'productId': e.key, 'qty': remaining, 'batchId': null});
          remaining = 0;
        }

        if (remaining > 0) {
          throw AuthException(
            'ආපසු තොගය අසාර්ථකයි',
            'Could not allocate full stock return',
          );
        }
      }

      await sync.enqueueInTransaction(
        shopId: session.shop.id,
        deviceId: session.device.id,
        eventType: 'refund',
        payload: {
          'refundId': opId,
          'originalSaleId': originalSaleId,
          'refundCents': refundCents,
          'returnToStock': returnToStockQty,
          'stockReturns': restored,
        },
      );
      return opId;
    });
  }

  Money totalOf(List<CartItem> items) =>
      Money(items.fold<int>(0, (s, i) => s + i.lineTotalCents));
}
