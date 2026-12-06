import 'package:drift/drift.dart';

/// Shop profile + which device is the active counter.
class Shops extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get nameSi => text().withDefault(const Constant('කූල්ස් ස්පොට්'))();
  TextColumn get mode => text()(); // demo | live
  TextColumn get activeDeviceId => text().nullable()();
  /// Local file path to a copied logo image (optional).
  TextColumn get logoPath => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

class Devices extends Table {
  TextColumn get id => text()();
  TextColumn get shopId => text()();
  TextColumn get label => text()();
  TextColumn get platform => text()(); // windows | android
  TextColumn get credentialHash => text().nullable()();
  BoolColumn get isActiveCounter => boolean().withDefault(const Constant(false))();
  DateTimeColumn get registeredAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

class Users extends Table {
  TextColumn get id => text()();
  TextColumn get shopId => text()();
  TextColumn get displayName => text()();
  TextColumn get role => text()(); // owner | cashier
  TextColumn get pinSalt => text()();
  TextColumn get pinHash => text()();
  IntColumn get failedAttempts => integer().withDefault(const Constant(0))();
  DateTimeColumn get lockedUntil => dateTime().nullable()();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();

  @override
  Set<Column> get primaryKey => {id};
}

class Products extends Table {
  TextColumn get id => text()();
  TextColumn get shopId => text()();
  TextColumn get sku => text()();
  TextColumn get nameEn => text()();
  TextColumn get nameSi => text()();
  TextColumn get category => text()(); // ice_cream | juice | toffee | short_eat | ingredient
  TextColumn get stockUnit => text()(); // piece | g | ml (legacy; prefer baseUnit)
  TextColumn get imageKey => text().nullable()();
  TextColumn get photoPath => text().nullable()();
  TextColumn get description => text().nullable()();
  /// stock | sellable — separates inventory from customer-facing products.
  TextColumn get kind => text().withDefault(const Constant('sellable'))();
  TextColumn get baseUnit => text().withDefault(const Constant('piece'))();
  BoolColumn get trackStock => boolean().withDefault(const Constant(true))();
  IntColumn get reorderLevel => integer().withDefault(const Constant(10))();
  BoolColumn get isSellable => boolean().withDefault(const Constant(true))();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();

  @override
  Set<Column> get primaryKey => {id};
}

/// Flavour / size variation of a sellable product (own price + recipe).
class ProductVariants extends Table {
  TextColumn get id => text()();
  TextColumn get shopId => text()();
  TextColumn get sellableProductId => text()();
  TextColumn get nameEn => text()();
  TextColumn get nameSi => text()();
  TextColumn get flavourLabel => text().nullable()();
  TextColumn get sizeLabel => text().nullable()();
  IntColumn get scoopCount => integer().withDefault(const Constant(0))();
  IntColumn get sellingPriceCents => integer()();
  BoolColumn get isDefault => boolean().withDefault(const Constant(false))();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();

  @override
  Set<Column> get primaryKey => {id};
}

/// Recipe lines: how much of a stock item one variant (or sellable) consumes.
class RecipeIngredients extends Table {
  TextColumn get id => text()();
  TextColumn get shopId => text()();
  /// Prefer variant; null means default recipe on the sellable product itself.
  TextColumn get variantId => text().nullable()();
  TextColumn get sellableProductId => text()();
  /// Null when ingredient is unresolved (placeholder name/unit only).
  TextColumn get stockItemId => text().nullable()();
  TextColumn get placeholderName => text().nullable()();
  TextColumn get placeholderUnit => text().nullable()(); // piece | g | ml
  IntColumn get qtyInBaseUnit => integer()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  TextColumn get note => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class Suppliers extends Table {
  TextColumn get id => text()();
  TextColumn get shopId => text()();
  TextColumn get name => text()();
  TextColumn get phone => text().nullable()();
  TextColumn get note => text().nullable()();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();

  @override
  Set<Column> get primaryKey => {id};
}

class StockPurchases extends Table {
  TextColumn get id => text()();
  TextColumn get shopId => text()();
  TextColumn get deviceId => text()();
  TextColumn get operatorId => text()();
  TextColumn get supplierId => text().nullable()();
  TextColumn get deliveryRef => text().nullable()();
  DateTimeColumn get purchasedAt => dateTime()();
  IntColumn get totalCostCents => integer().withDefault(const Constant(0))();
  TextColumn get note => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// FEFO batch created by a purchase / receive.
@DataClassName('StockBatch')
class StockBatches extends Table {
  TextColumn get id => text()();
  TextColumn get shopId => text()();
  TextColumn get productId => text()();
  TextColumn get purchaseId => text().nullable()();
  TextColumn get packId => text().nullable()();
  TextColumn get batchCode => text().nullable()();
  IntColumn get qtyPurchased => integer()();
  IntColumn get qtyRemaining => integer()();
  IntColumn get unitsPerPackSnapshot => integer().withDefault(const Constant(1))();
  /// Exact unopened pack count when opening is tracked; null = not tracked.
  IntColumn get unopenedPacks => integer().nullable()();
  IntColumn get costCents => integer().withDefault(const Constant(0))();
  TextColumn get supplierId => text().nullable()();
  DateTimeColumn get purchasedAt => dateTime()();
  DateTimeColumn get receivedAt => dateTime().nullable()();
  DateTimeColumn get expiryDate => dateTime().nullable()();
  BoolColumn get expiryKnown => boolean().withDefault(const Constant(false))();
  IntColumn get usableDaysAfterOpen => integer().nullable()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

class StockAdjustments extends Table {
  TextColumn get id => text()();
  TextColumn get shopId => text()();
  TextColumn get productId => text()();
  IntColumn get qty => integer()(); // positive amount removed (or absolute for correction)
  TextColumn get reason => text()(); // damaged | expired | dropped | extra_usage | internal | correction
  TextColumn get note => text().nullable()();
  TextColumn get operatorId => text()();
  TextColumn get shiftId => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Sellable / receivable pack with conversion snapshot capability.
class Packs extends Table {
  TextColumn get id => text()();
  TextColumn get productId => text()();
  TextColumn get label => text()();
  TextColumn get labelSi => text()();
  /// cup | tub | bottle | packet | tray | box | loose | custom
  TextColumn get packKind => text().withDefault(const Constant('packet'))();
  IntColumn get unitsPerPack => integer()(); // base units inside one package
  IntColumn get purchaseCostCents => integer().withDefault(const Constant(0))();
  IntColumn get sellingPriceCents => integer()();
  TextColumn get barcode => text().nullable()();
  BoolColumn get isDefaultSell => boolean().withDefault(const Constant(false))();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();

  @override
  Set<Column> get primaryKey => {id};
}

class BarcodeMaps extends Table {
  TextColumn get id => text()();
  TextColumn get shopId => text()();
  TextColumn get codeNormalized => text()();
  TextColumn get packId => text()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

class StockBalances extends Table {
  TextColumn get productId => text()();
  IntColumn get quantity => integer()(); // pieces, grams, or ml
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {productId};
}

/// Ice cream scoop calibration (grams per scoop) + tare for tubs.
class ScoopConfigs extends Table {
  TextColumn get productId => text()();
  IntColumn get scoopGrams => integer()();
  IntColumn get emptyTubTareGrams => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {productId};
}

class Recipes extends Table {
  TextColumn get id => text()();
  TextColumn get sellableProductId => text()();
  TextColumn get ingredientProductId => text()();
  IntColumn get quantityPerSale => integer()(); // in ingredient stock unit
  TextColumn get note => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class JuiceBatches extends Table {
  TextColumn get id => text()();
  TextColumn get shopId => text()();
  TextColumn get juiceProductId => text()();
  IntColumn get fruitConsumedQty => integer()();
  TextColumn get fruitProductId => text()();
  IntColumn get yieldedMl => integer()();
  IntColumn get remainingMl => integer()();
  TextColumn get operatorId => text()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

class Shifts extends Table {
  TextColumn get id => text()();
  TextColumn get shopId => text()();
  TextColumn get deviceId => text()();
  TextColumn get openedBy => text()();
  DateTimeColumn get openedAt => dateTime()();
  IntColumn get openingFloatCents => integer()();
  TextColumn get closedBy => text().nullable()();
  DateTimeColumn get closedAt => dateTime().nullable()();
  IntColumn get countedCashCents => integer().nullable()();
  IntColumn get expectedCashCents => integer().nullable()();
  IntColumn get cashVarianceCents => integer().nullable()();
  TextColumn get businessDate => text()(); // Asia/Colombo yyyy-MM-dd

  @override
  Set<Column> get primaryKey => {id};
}

class Sales extends Table {
  TextColumn get id => text()();
  TextColumn get shopId => text()();
  TextColumn get deviceId => text()();
  TextColumn get shiftId => text()();
  TextColumn get billNumber => text()();
  TextColumn get cashierId => text()();
  DateTimeColumn get createdAt => dateTime()();
  TextColumn get businessDate => text()();
  IntColumn get totalCents => integer()();
  TextColumn get paymentType => text()(); // cash | qr
  IntColumn get tenderedCents => integer().withDefault(const Constant(0))();
  IntColumn get changeCents => integer().withDefault(const Constant(0))();
  BoolColumn get qrConfirmed => boolean().withDefault(const Constant(false))();
  TextColumn get status => text().withDefault(const Constant('committed'))(); // committed | voided | refunded
  TextColumn get refundOfSaleId => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class SaleLines extends Table {
  TextColumn get id => text()();
  TextColumn get saleId => text()();
  TextColumn get productId => text()();
  TextColumn get packId => text().nullable()();
  TextColumn get nameSnapshot => text()();
  IntColumn get quantity => integer()();
  TextColumn get unit => text()();
  IntColumn get unitPriceCents => integer()();
  IntColumn get lineTotalCents => integer()();
  IntColumn get deductedBaseQty => integer().withDefault(const Constant(0))();
  TextColumn get metaJson => text().withDefault(const Constant('{}'))(); // scoops, flavours, etc.

  @override
  Set<Column> get primaryKey => {id};
}

class StockReceipts extends Table {
  TextColumn get id => text()();
  TextColumn get shopId => text()();
  TextColumn get deviceId => text()();
  TextColumn get operatorId => text()();
  DateTimeColumn get createdAt => dateTime()();
  TextColumn get deliveryRef => text().nullable()();
  TextColumn get status => text().withDefault(const Constant('committed'))();

  @override
  Set<Column> get primaryKey => {id};
}

class StockReceiptLines extends Table {
  TextColumn get id => text()();
  TextColumn get receiptId => text()();
  TextColumn get productId => text()();
  TextColumn get packId => text().nullable()();
  IntColumn get packsEntered => integer().withDefault(const Constant(0))();
  IntColumn get unitsPerPackSnapshot => integer().withDefault(const Constant(1))();
  IntColumn get baseQtyAdded => integer()();
  IntColumn get oldBalance => integer()();
  IntColumn get newBalance => integer()();
  TextColumn get batchExpiry => text().nullable()();
  TextColumn get barcodeUsed => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class StockMovements extends Table {
  TextColumn get id => text()();
  TextColumn get shopId => text()();
  TextColumn get productId => text()();
  TextColumn get reason => text()(); // sale | receive | waste | adjustment | refund_return | juice_prep | count
  IntColumn get deltaQty => integer()();
  IntColumn get balanceAfter => integer()();
  TextColumn get refType => text().nullable()();
  TextColumn get refId => text().nullable()();
  TextColumn get operatorId => text()();
  TextColumn get shiftId => text().nullable()();
  TextColumn get note => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

class CashMovements extends Table {
  TextColumn get id => text()();
  TextColumn get shopId => text()();
  TextColumn get shiftId => text()();
  TextColumn get type => text()(); // in | out | refund | sale | opening | closing_adjust
  IntColumn get amountCents => integer()();
  TextColumn get reason => text().nullable()();
  TextColumn get operatorId => text()();
  TextColumn get authorizedBy => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

class StockCounts extends Table {
  TextColumn get id => text()();
  TextColumn get shopId => text()();
  TextColumn get shiftId => text().nullable()();
  TextColumn get productId => text()();
  IntColumn get expectedQty => integer()();
  IntColumn get measuredQty => integer()();
  IntColumn get varianceQty => integer()();
  TextColumn get operatorId => text()();
  TextColumn get note => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

class SyncEvents extends Table {
  TextColumn get id => text()();
  TextColumn get shopId => text()();
  TextColumn get deviceId => text()();
  IntColumn get sequence => integer()();
  TextColumn get eventType => text()();
  TextColumn get payloadJson => text()();
  DateTimeColumn get createdAt => dateTime()();
  TextColumn get status => text().withDefault(const Constant('pending'))(); // pending | acked | failed
  TextColumn get lastError => text().nullable()();
  DateTimeColumn get ackedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class PriceHistory extends Table {
  TextColumn get id => text()();
  TextColumn get packId => text()();
  IntColumn get sellingPriceCents => integer()();
  IntColumn get purchaseCostCents => integer()();
  IntColumn get unitsPerPack => integer()();
  DateTimeColumn get effectiveFrom => dateTime()();
  TextColumn get changedBy => text()();

  @override
  Set<Column> get primaryKey => {id};
}

class AppMeta extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

/// Local daily sales history for demand forecasting (live shop only).
class DailyProductStats extends Table {
  TextColumn get shopId => text()();
  TextColumn get productSku => text()();
  TextColumn get businessDate => text()();
  IntColumn get unitsSold => integer().nullable()();
  BoolColumn get soldOutEarly => boolean().withDefault(const Constant(false))();
  BoolColumn get isClosedDay => boolean().withDefault(const Constant(false))();
  BoolColumn get isSynthetic => boolean().withDefault(const Constant(false))();
  /// open_zero | missing | closed | sold — for owner-facing progress.
  TextColumn get dayKind => text().withDefault(const Constant('sold'))();

  @override
  Set<Column> get primaryKey => {shopId, productSku, businessDate};
}

class ForecastSnapshots extends Table {
  TextColumn get id => text()();
  TextColumn get shopId => text()();
  TextColumn get productSku => text()();
  /// Date the prediction was made for (shop business date).
  TextColumn get targetDate => text()();
  /// Date the snapshot was saved (must be before target; immutable after save).
  TextColumn get savedOnDate => text()();
  IntColumn get weekdayEstimate => integer().nullable()();
  IntColumn get mlEstimate => integer().nullable()();
  IntColumn get actualUnits => integer().nullable()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

class ShopWeeklyHours extends Table {
  TextColumn get shopId => text()();
  /// 0=Mon … 6=Sun
  IntColumn get weekday => integer()();
  BoolColumn get isClosed => boolean().withDefault(const Constant(false))();
  TextColumn get openTime => text().nullable()(); // HH:mm
  TextColumn get closeTime => text().nullable()();

  @override
  Set<Column> get primaryKey => {shopId, weekday};
}

class CalendarDays extends Table {
  TextColumn get id => text()();
  TextColumn get shopId => text()();
  TextColumn get dayDate => text()(); // yyyy-MM-dd
  TextColumn get status => text()(); // open | closed
  TextColumn get openTime => text().nullable()();
  TextColumn get closeTime => text().nullable()();
  TextColumn get closureReason => text().nullable()();
  TextColumn get reopenDate => text().nullable()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

class CalendarNotes extends Table {
  TextColumn get id => text()();
  TextColumn get shopId => text()();
  TextColumn get dayDate => text()();
  TextColumn get body => text()();
  TextColumn get visibility => text()(); // owner | staff
  TextColumn get createdBy => text()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

class CalendarReminders extends Table {
  TextColumn get id => text()();
  TextColumn get shopId => text()();
  TextColumn get title => text()();
  TextColumn get audience => text()(); // owner | staff | both
  /// one_time | weekly
  TextColumn get repeatRule => text()();
  /// First / next due local date yyyy-MM-dd
  TextColumn get dueDate => text()();
  TextColumn get dueTime => text().withDefault(const Constant('16:00'))();
  /// For weekly: 0=Mon … 6=Sun
  IntColumn get weekday => integer().nullable()();
  BoolColumn get active => boolean().withDefault(const Constant(true))();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

class CalendarReminderCompletions extends Table {
  TextColumn get id => text()();
  TextColumn get reminderId => text()();
  TextColumn get occurrenceDate => text()();
  TextColumn get completedBy => text()();
  DateTimeColumn get completedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Owner-defined product categories (beyond built-in defaults).
class ShopCategories extends Table {
  TextColumn get id => text()();
  TextColumn get shopId => text()();
  TextColumn get key => text()(); // slug stored on products.category
  TextColumn get labelEn => text()();
  TextColumn get labelSi => text()();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {id};
}

/// Measured yield conversions, e.g. 1 mango piece → 180 g usable fruit.
class UnitConversions extends Table {
  TextColumn get id => text()();
  TextColumn get shopId => text()();
  TextColumn get stockItemId => text()();
  TextColumn get fromUnit => text()(); // usually piece
  TextColumn get toUnit => text()(); // g | ml
  IntColumn get fromQty => integer().withDefault(const Constant(1))();
  IntColumn get toQty => integer()(); // base units produced
  TextColumn get note => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Immutable COGS snapshot for ingredients taken at checkout.
class SaleIngredientCosts extends Table {
  TextColumn get id => text()();
  TextColumn get saleId => text()();
  TextColumn get saleLineId => text()();
  TextColumn get stockItemId => text()();
  TextColumn get batchId => text().nullable()();
  IntColumn get qty => integer()();
  IntColumn get totalCostCents => integer()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}
