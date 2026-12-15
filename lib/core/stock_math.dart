/// Pure stock / recipe arithmetic used by services and acceptance tests.
class StockMath {
  /// Marker on [Recipes.note] for a flavour-chosen scoop slot.
  static const flavourSlotNote = 'flavour_slot';

  /// Canonical storage units in the DB.
  static const baseUnits = {'piece', 'g', 'ml'};

  /// Pack kinds for packaging labels.
  static const packKinds = [
    'cup',
    'tub',
    'bottle',
    'packet',
    'tray',
    'box',
    'loose',
    'custom',
  ];

  /// Default product categories (shop may add custom via ShopCategories).
  static const defaultCategories = [
    'ice_cream',
    'juice',
    'toffee',
    'short_eat',
    'drinks',
    'toppings',
    'packaging',
    'fruit',
    'dairy',
    'ingredient',
  ];

  /// Pack conversion: packs * unitsPerPack → base units.
  static int packsToBase(int packs, int unitsPerPack) {
    if (packs < 0 || unitsPerPack <= 0) {
      throw ArgumentError('packs>=0 and unitsPerPack>0 required');
    }
    return packs * unitsPerPack;
  }

  /// Approximate whole packages represented by [baseQty] (floor). Label as estimate.
  static int equivalentPacks(int baseQty, int unitsPerPack) {
    if (unitsPerPack <= 0 || baseQty <= 0) return 0;
    return baseQty ~/ unitsPerPack;
  }

  /// Normalize a unit string to a canonical base unit, or null if unknown.
  static String? canonicalBaseUnit(String unit) {
    final u = unit.trim().toLowerCase();
    switch (u) {
      case 'piece':
      case 'pcs':
      case 'pc':
      case 'each':
      case 'bar':
      case 'bun':
        return 'piece';
      case 'g':
      case 'gram':
      case 'grams':
        return 'g';
      case 'kg':
      case 'kilogram':
      case 'kilograms':
        return 'g';
      case 'ml':
      case 'millilitre':
      case 'milliliter':
        return 'ml';
      case 'l':
      case 'litre':
      case 'liter':
      case 'litres':
      case 'liters':
        return 'ml';
      default:
        return baseUnits.contains(u) ? u : null;
    }
  }

  /// Convert a display quantity in [unit] into integer base units.
  /// Supports decimals for kg/L/g/ml (e.g. 2.5 kg → 2500 g). Pieces must be whole.
  static int toBaseQty(num quantity, String unit) {
    if (quantity < 0) throw ArgumentError('quantity must be >= 0');
    final u = unit.trim().toLowerCase();
    switch (u) {
      case 'piece':
      case 'pcs':
      case 'pc':
      case 'each':
      case 'bar':
      case 'bun':
        if (quantity != quantity.roundToDouble()) {
          throw ArgumentError('Pieces must be whole numbers');
        }
        return quantity.round();
      case 'g':
      case 'gram':
      case 'grams':
        return (quantity).round();
      case 'kg':
      case 'kilogram':
      case 'kilograms':
        return (quantity * 1000).round();
      case 'ml':
      case 'millilitre':
      case 'milliliter':
        return (quantity).round();
      case 'l':
      case 'litre':
      case 'liter':
      case 'litres':
      case 'liters':
        return (quantity * 1000).round();
      default:
        throw ArgumentError('Unsupported unit: $unit');
    }
  }

  /// True when [fromUnit] can convert into [toUnit] (same base family).
  static bool unitsCompatible(String fromUnit, String toUnit) {
    final a = canonicalBaseUnit(fromUnit);
    final b = canonicalBaseUnit(toUnit);
    return a != null && a == b;
  }

  /// Apply a yield conversion: fromQty of fromUnit → toQty of toUnit.
  static int applyYield({
    required int inputBaseQty,
    required int fromQty,
    required int toQty,
  }) {
    if (fromQty <= 0 || toQty <= 0) {
      throw ArgumentError('yield conversion quantities must be > 0');
    }
    return (inputBaseQty * toQty) ~/ fromQty;
  }

  /// Round milli-cents to cents (half-up).
  static int roundMilliToCents(int milliCents) {
    if (milliCents >= 0) return (milliCents + 500) ~/ 1000;
    return -((-milliCents + 500) ~/ 1000);
  }

  /// Proportional cost in milli-cents: keeps precision until final round.
  static int batchTakeCostMilliCents({
    required int costCents,
    required int qtyPurchased,
    required int takeQty,
  }) {
    if (takeQty <= 0 || qtyPurchased <= 0 || costCents <= 0) return 0;
    return (costCents * 1000 * takeQty) ~/ qtyPurchased;
  }

  /// Cost for [qty] taken from a batch; rounds once at the end (half-up).
  /// Example: 100 cents / 300 ml × 150 ml → 50 cents.
  static int batchTakeCostCents({
    required int costCents,
    required int qtyPurchased,
    required int takeQty,
  }) {
    return roundMilliToCents(
      batchTakeCostMilliCents(
        costCents: costCents,
        qtyPurchased: qtyPurchased,
        takeQty: takeQty,
      ),
    );
  }

  /// Unit cost in milli-cents (no early rounding).
  static int batchUnitCostMilliCents({
    required int costCents,
    required int qtyPurchased,
  }) {
    if (qtyPurchased <= 0 || costCents <= 0) return 0;
    return (costCents * 1000) ~/ qtyPurchased;
  }

  /// Unit cost in cents — prefer [batchTakeCostCents] for quantities.
  static int batchUnitCostCents({
    required int costCents,
    required int qtyPurchased,
  }) {
    return roundMilliToCents(
      batchUnitCostMilliCents(costCents: costCents, qtyPurchased: qtyPurchased),
    );
  }

  /// Allocate [needQty] from pooled remaining value/qty without per-unit floor.
  static int pooledQtyCostCents({
    required int remainingValueCents,
    required int remainingQty,
    required int needQty,
  }) {
    if (needQty <= 0 || remainingQty <= 0 || remainingValueCents <= 0) return 0;
    return roundMilliToCents(
      (remainingValueCents * 1000 * needQty) ~/ remainingQty,
    );
  }

  /// Total delivery cost from per-package or whole-delivery price mode.
  static int deliveryTotalCostCents({
    required bool priceIsPerPackage,
    required int priceCents,
    required int packageCount,
  }) {
    if (priceCents < 0 || packageCount < 0) {
      throw ArgumentError('price and package count must be >= 0');
    }
    return priceIsPerPackage ? priceCents * packageCount : priceCents;
  }

  /// Scoop grams: single=scoopGrams, double=2*scoopGrams. Mixed flavours split equally by scoop count.
  static Map<String, int> scoopDeduction({
    required int scoopGrams,
    required List<String> flavourIds,
    required int scoopCount,
  }) {
    if (scoopCount <= 0 || flavourIds.isEmpty) {
      throw ArgumentError('scoopCount and flavours required');
    }
    final total = scoopGrams * scoopCount;
    final per = total ~/ flavourIds.length;
    final remainder = total % flavourIds.length;
    final out = <String, int>{};
    for (var i = 0; i < flavourIds.length; i++) {
      final id = flavourIds[i];
      out[id] = (out[id] ?? 0) + per + (i < remainder ? 1 : 0);
    }
    return out;
  }

  /// Ice cream expected balance after sales and waste (grams).
  static int iceCreamExpected({
    required int openingNetGrams,
    required int soldGrams,
    required int wasteGrams,
  }) =>
      openingNetGrams - soldGrams - wasteGrams;

  static int unexplainedShortage({
    required int expectedGrams,
    required int measuredGrams,
  }) =>
      expectedGrams - measuredGrams;

  /// Juice: finished balance after cup sales.
  static int juiceFinishedBalance({
    required int yieldedMl,
    required int soldCups,
    required int juiceMlPerCup,
  }) =>
      yieldedMl - (soldCups * juiceMlPerCup);

  /// Cash drawer expected.
  static int expectedCashCents({
    required int openingFloatCents,
    required int cashSalesCents,
    required int cashRefundsCents,
    required int cashInCents,
    required int cashOutCents,
  }) =>
      openingFloatCents +
      cashSalesCents -
      cashRefundsCents +
      cashInCents -
      cashOutCents;

  /// Default reorder level when the catalogue has no custom threshold.
  static int reorderLevel(String stockUnit) {
    final base = canonicalBaseUnit(stockUnit) ?? stockUnit;
    return base == 'g' || base == 'ml' ? 500 : 10;
  }

  /// Sort key: sold-out first (0), then below reorder (1), then healthy (2).
  static int restockPriority(int quantity, String stockUnit) {
    if (quantity <= 0) return 0;
    if (quantity <= reorderLevel(stockUnit)) return 1;
    return 2;
  }

  static int grossProfitCents({required int revenueCents, required int cogsCents}) =>
      revenueCents - cogsCents;

  static double? grossMarginPct({required int revenueCents, required int cogsCents}) {
    if (revenueCents <= 0) return null;
    return (revenueCents - cogsCents) * 100.0 / revenueCents;
  }
}
