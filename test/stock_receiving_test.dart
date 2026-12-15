import 'dart:convert';

import 'package:cools_spot/app_state.dart';
import 'package:cools_spot/data/db/app_database.dart';
import 'package:cools_spot/services/auth_service.dart';
import 'package:cools_spot/ui/screens/receive_screen.dart';
import 'package:cools_spot/ui/screens/stock_screen.dart';
import 'package:cools_spot/ui/theme/app_theme.dart';
import 'package:cools_spot/ui/widgets/pack_quantity_fields.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<AppState> prepare({bool sinhala = false}) async {
    SharedPreferences.setMockInitialValues({'app_lang': sinhala ? 'si' : 'en'});
    final app = AppState();
    await app.init(database: AppDatabase.memory());
    await app.signIn('1234');
    app.flashOk('');
    addTearDown(() async {
      app.dispose();
      await app.db.close();
    });
    return app;
  }

  test('quantities preserve whole ml, grams and pieces', () {
    expect(parseStockAmount('5', 'L'), 5000);
    expect(parseStockAmount('1.035', 'kg'), 1035);
    expect(parseStockAmount('0.001', 'L'), 1);
    expect(parseStockAmount('0.0001', 'L'), isNull);
    expect(parseStockAmount('1.4', 'piece'), isNull);
    expect(parseStockAmount('-1', 'g'), isNull);
    expect(parseStockAmount('0', 'ml'), isNull);
    expect(parseStockAmount('NaN', 'L'), isNull);
    expect(stockQuantityLabel(25000, 'ml', false), '25 L');
    expect(stockQuantityLabel(24900, 'ml', false), '24.9 L');
  });

  test('complete delivery records batch sizes, cost and one sync event', () async {
    final app = await prepare();
    final stock = app.stock;
    final pack = (await stock.findPackByBarcode('CS-MILK-100ML'))!;
    final before = await app.catalog.balanceOf(pack.productId);
    final large = await stock.previewReceive(
      pack: pack, packsEntered: 5, unitsPerPackOverride: 5000,
      priceEnteredCents: 123450, batchExpiry: '2099-01-01',
      barcodeUsed: 'NEW-MILK-PACK', linkBarcodeOnReceive: true,
    );
    expect(large.baseQty, 25000);
    expect(large.costCents, 617250);
    expect(await stock.findPackByBarcode('NEW-MILK-PACK'), isNull);
    final small = await stock.previewReceive(
      pack: pack, packsEntered: 3, priceEnteredCents: 6000, priceIsPerPackage: false,
    );
    expect(small.costCents, 6000);
    expect(small.baseQty, 300);
    for (var i = 0; i < 2; i++) {
      await stock.confirmReceive(session: app.session!, lines: [large, small], receiptId: 'one-delivery');
    }
    expect(await app.catalog.balanceOf(pack.productId), before + 25300);
    expect(await app.inventory.availableQty(pack.productId), before + 25300);
    expect((await stock.findPackByBarcode('NEW-MILK-PACK'))?.id, pack.id);
    final batches = await (app.db.select(app.db.stockBatches)
      ..where((b) => b.purchaseId.equals('one-delivery'))).get();
    expect(batches.length, 2);
    final larger = batches.singleWhere((b) => b.qtyRemaining == 25000);
    expect(larger.unitsPerPackSnapshot, 5000);
    expect(larger.unopenedPacks, 5);
    expect(larger.costCents, 617250);
    expect(larger.expiryKnown, isTrue);
    final event = (await app.syncQueue.pending()).singleWhere((e) => e.eventType == 'stock_receive');
    final payload = jsonDecode(event.payloadJson);
    expect(payload['lines'][0]['baseQty'], 25000);
    expect(payload['lines'][1]['baseQty'], 300);
    expect(payload['lines'][0]['batchId'], larger.id);
  });

  test('invalid quantities, invalid dates and recipe-only deliveries are rejected', () async {
    final app = await prepare();
    final stock = app.stock;
    final pack = (await stock.findPackByBarcode('CS-MILK-100ML'))!;
    await expectLater(stock.previewReceive(pack: pack, packsEntered: 0), throwsFormatException);
    await expectLater(stock.previewReceive(pack: pack, packsEntered: 2, unitsPerPackOverride: 0), throwsFormatException);
    await expectLater(stock.previewReceive(pack: pack, packsEntered: 1, batchExpiry: '2027-02-30'), throwsFormatException);
    final product = (await app.inventory.listSellables()).singleWhere((p) => p.sku == 'choco_cone');
    final cone = (await stock.packsForProduct(product.id)).first;
    final milkLine = await stock.previewReceive(pack: pack, packsEntered: 2, barcodeUsed: 'TEMP', linkBarcodeOnReceive: true);
    final coneLine = await stock.previewReceive(pack: cone, packsEntered: 1);
    await expectLater(
      stock.confirmReceive(session: app.session!, lines: [milkLine, coneLine]),
      throwsA(isA<AuthException>()),
    );
    expect(await app.catalog.balanceOf(pack.productId), milkLine.oldBalance);
    expect(await stock.findPackByBarcode('TEMP'), isNull);
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
    await tester.pumpAndSettle();
  }

  Future<AppState> mount(WidgetTester tester, Size size, Widget screen, {bool sinhala = false}) async {
    final app = (await tester.runAsync(() => prepare(sinhala: sinhala)))!;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: app,
        child: MaterialApp(theme: AppTheme.light(), home: Scaffold(body: screen)),
      ),
    );
    await settle(tester);
    return app;
  }

  for (final size in [const Size(320, 568), const Size(1440, 960)]) {
    testWidgets('receive five 5 L tubs from inventory at ${size.width}', (tester) async {
      final si = size.width < 500;
      final app = await mount(tester, size, StockScreen(
        onAddItem: () async {},
        onEditItem: (_) async {},
        onOpenReceive: () async {},
      ), sinhala: si);
      await tester.enterText(find.byType(TextField).first, 'milk_packet');
      await tester.pumpAndSettle();
      expect(find.text('10 L'), findsOneWidget);
      final add = find.text(app.s.addStock);
      await tester.ensureVisible(add);
      await tester.tap(add);
      await settle(tester);
      expect(find.byType(PackQuantityFields), findsOneWidget);
      final count = find.byKey(const ValueKey('pack-count'));
      final sizeField = find.byKey(const ValueKey('pack-size'));
      await tester.enterText(count, '5');
      await tester.enterText(sizeField, '5');
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('L').last);
      await tester.pumpAndSettle();
      expect(find.text('5 × 5 L = 25 L (25,000 ml)'), findsOneWidget);
      final cost = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextFormField)).first;
      await tester.ensureVisible(cost);
      await tester.enterText(cost, '750.50');
      await tester.pumpAndSettle();
      expect(find.textContaining('Rs. 3752.50'), findsOneWidget);
      final submit = find.widgetWithText(FilledButton, app.s.addStock);
      await tester.tap(submit);
      await settle(tester);
      expect(find.text('35 L'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('desktop delivery stays pending until confirmed', (tester) async {
    final app = await mount(tester, const Size(1220, 820), const ReceiveScreen());
    await tester.tap(find.text(app.s.chooseStock));
    await settle(tester);
    await tester.enterText(find.descendant(of: find.byType(Dialog), matching: find.byType(TextField)), 'milk_packet');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Milk'));
    await settle(tester);
    await tester.tap(find.text('Add to delivery'));
    await settle(tester);
    expect(find.text('1 × 100 ml = 100 ml'), findsOneWidget);
    await tester.runAsync(() async {
      final pack = (await app.stock.findPackByBarcode('CS-MILK-100ML'))!;
      expect(await app.catalog.balanceOf(pack.productId), 10000);
    });
    await tester.tap(find.text('Confirm delivery'));
    await settle(tester);
    await tester.runAsync(() async {
      final pack = (await app.stock.findPackByBarcode('CS-MILK-100ML'))!;
      expect(await app.catalog.balanceOf(pack.productId), 10100);
    });
    expect(tester.takeException(), isNull);
  });
}
