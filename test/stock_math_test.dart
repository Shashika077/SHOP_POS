import 'package:cools_spot/core/barcode_util.dart';
import 'package:cools_spot/core/money.dart';
import 'package:cools_spot/core/stock_math.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('acceptance calculations', () {
    test('toffee pack 3 x 50 = +150', () {
      expect(StockMath.packsToBase(3, 50), 150);
    });

    test('kg/l decimals convert to base units; pieces stay whole', () {
      expect(StockMath.toBaseQty(2.5, 'kg'), 2500);
      expect(StockMath.toBaseQty(1.5, 'L'), 1500);
      expect(StockMath.toBaseQty(10, 'piece'), 10);
      expect(StockMath.equivalentPacks(1750, 350), 5);
      expect(
        StockMath.deliveryTotalCostCents(
          priceIsPerPackage: false,
          priceCents: 9000,
          packageCount: 5,
        ),
        9000,
      );
      expect(
        StockMath.batchTakeCostCents(
          costCents: 1000,
          qtyPurchased: 100,
          takeQty: 25,
        ),
        250,
      );
      // Fractional unit cost must not floor before multiply: 100¢/300ml × 150 = 50¢.
      expect(
        StockMath.batchTakeCostCents(
          costCents: 100,
          qtyPurchased: 300,
          takeQty: 150,
        ),
        50,
      );
      expect(
        StockMath.pooledQtyCostCents(
          remainingValueCents: 100,
          remainingQty: 300,
          needQty: 150,
        ),
        50,
      );
    });

    test('vanilla 2400g: 3 singles + 1 double @60g, 20g waste → expected 2080, measured 2050 → shortage 30', () {
      final sold = StockMath.scoopDeduction(
        scoopGrams: 60,
        flavourIds: ['vanilla'],
        scoopCount: 3 + 2, // three singles + one double
      );
      expect(sold['vanilla'], 300);
      final expected = StockMath.iceCreamExpected(
        openingNetGrams: 2400,
        soldGrams: sold['vanilla']!,
        wasteGrams: 20,
      );
      expect(expected, 2080);
      expect(StockMath.unexplainedShortage(expectedGrams: expected, measuredGrams: 2050), 30);
    });

    test('juice 2000ml, two cups of 250ml → 1500ml', () {
      expect(
        StockMath.juiceFinishedBalance(yieldedMl: 2000, soldCups: 2, juiceMlPerCup: 250),
        1500,
      );
    });

    test('cash float 2000 + sales 5000 − 0 + 0 − 0 = 7000; legacy QR excluded', () {
      expect(
        StockMath.expectedCashCents(
          openingFloatCents: 200000,
          cashSalesCents: 500000,
          cashRefundsCents: 0,
          cashInCents: 0,
          cashOutCents: 0,
        ),
        700000,
      );
    });

    test('open 1300 + cash sale 350 = expected 1650', () {
      expect(
        StockMath.expectedCashCents(
          openingFloatCents: 130000,
          cashSalesCents: 35000,
          cashRefundsCents: 0,
          cashInCents: 0,
          cashOutCents: 0,
        ),
        165000,
      );
    });

    test('sold-out sorts before low stock', () {
      expect(StockMath.restockPriority(0, 'piece'), 0);
      expect(StockMath.restockPriority(5, 'piece'), 1);
      expect(StockMath.restockPriority(50, 'piece'), 2);
    });
  });

  group('money and barcodes', () {
    test('exact money', () {
      expect(Money.lkr(150) + Money.lkr(25), Money.lkr(175));
      expect(Money(15000).lkrLabel, 'Rs. 150.00');
      expect(Money(15000).changeRupees, '150');
    });

    test('UPC-A normalizes to EAN-13 with leading zero', () {
      expect(BarcodeUtil.normalize('123456789012'), '0123456789012');
      expect(BarcodeUtil.normalize('0123456789012'), '0123456789012');
    });

    test('payment QR distinguished', () {
      expect(BarcodeUtil.isPaymentQr('https://pay.example/xyz'), isTrue);
      expect(BarcodeUtil.looksLikeProductCode('CS-VANILLA-TUB'), isTrue);
    });
  });
}
