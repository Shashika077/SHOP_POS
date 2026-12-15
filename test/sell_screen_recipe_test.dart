import 'package:cools_spot/app_state.dart';
import 'package:cools_spot/data/db/app_database.dart';
import 'package:cools_spot/services/inventory_service.dart';
import 'package:cools_spot/ui/screens/sell_screen.dart';
import 'package:cools_spot/ui/theme/app_theme.dart';
import 'package:cools_spot/ui/widgets/product_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _OfflineCounter extends AppState {
  @override
  Future<bool> syncNow() async => false;
}

void main() {
  Future<AppState> mount(
    WidgetTester tester,
    Size size,
    Future<void> Function(AppState) configure, {
    String lang = 'en',
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final app = _OfflineCounter();
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({'app_lang': lang});
      await app.init(database: AppDatabase.memory());
      await app.signIn('1234');
      await configure(app);
      await app.signIn('0000');
      app.flashOk('');
    });
    addTearDown(() async {
      app.dispose();
      await app.db.close();
    });
    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: app,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: SellScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return app;
  }

  Future<void> search(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField).first, text);
    await tester.pumpAndSettle();
    expect(find.byType(ProductTile), findsOneWidget);
  }

  Future<void> scan(WidgetTester tester, String code) async {
    await tester.enterText(find.byType(TextField).first, code);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'Fixed scoop and scanned ice cream share stock across the mobile cart',
    (tester) async {
      late String tub, cone, tissue;
      final app = await mount(tester, const Size(360, 640), (app) async {
        final owner = app.session!;
        Future<String> stock(String name, int qty, {bool liquid = false}) =>
            app.catalog.createStockItem(
              session: owner,
              nameEn: name,
              nameSi: '',
              category: liquid ? 'ice_cream' : 'packaging',
              baseUnit: liquid ? 'ml' : 'piece',
              imageKey: 'icecream',
              openingQty: qty,
              unitsPerPack: liquid ? 5000 : 1,
            );
        tub = await stock('Test ice cream', 25000, liquid: true);
        cone = await stock('Test wafer', 2);
        tissue = await stock('Test tissue', 10);
        final recipe = [
          RecipeLine(stockItemId: tub, qtyInBaseUnit: 100),
          RecipeLine(stockItemId: cone, qtyInBaseUnit: 1),
          RecipeLine(stockItemId: tissue, qtyInBaseUnit: 2),
        ];
        final single = (await app.inventory.listSellables()).firstWhere(
          (p) => p.sku == 'scoop_single',
        );
        await app.inventory.setRecipe(
          session: owner,
          sellableProductId: single.id,
          lines: recipe,
        );
        await app.catalog.createSellableItem(
          session: owner,
          nameEn: 'Test cone',
          nameSi: '',
          category: 'ice_cream',
          stockUnit: 'piece',
          sellingPriceCents: 20000,
          imageKey: 'icecream',
          barcode: 'TEST-ICE',
          recipe: recipe,
        );
      });
      await search(tester, 'Single scoop');
      expect(find.text('2 available'), findsOneWidget);
      await tester.tap(find.byType(ProductTile));
      await tester.pumpAndSettle();
      expect(find.text(app.s.pickFlavour), findsNothing);
      expect(app.cart.single.flavourProductIds, isEmpty);
      await search(tester, 'Test cone');
      expect(find.text('1 available'), findsOneWidget);
      await scan(tester, 'TEST-ICE');
      expect(app.cart, hasLength(2));
      await scan(tester, 'TEST-ICE');
      expect(app.lastError, contains('Test wafer'));
      expect(app.lastSuccess, isNull);
      await tester.tap(find.textContaining('Cart (2)'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Increase quantity').first);
      await tester.pumpAndSettle();
      expect(app.cart.first.quantity, 1);
      expect(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.textContaining('Test wafer'),
        ),
        findsOneWidget,
      );
      expect(await app.catalog.balanceOf(cone), 2);
      await tester.tap(find.text(app.s.pay).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text(app.s.exactAmount));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, app.s.takeCash).last);
      await tester.pumpAndSettle();
      expect(find.text(app.s.saleComplete), findsOneWidget);
      expect(app.cart, isEmpty);
      expect(await app.catalog.balanceOf(tub), 24800);
      expect(await app.catalog.balanceOf(cone), 0);
      expect(await app.catalog.balanceOf(tissue), 6);
      await tester.tap(find.text(app.s.nextSale));
      await tester.pumpAndSettle();
      await search(tester, 'Test cone');
      expect(find.text('Sold out'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'A Windows cashier can choose a variant, increase and remove it',
    (tester) async {
      late String variant;
      final app = await mount(tester, const Size(1280, 800), (app) async {
        final juice = (await app.inventory.listSellables()).firstWhere(
          (p) => p.sku == 'lime_juice',
        );
        variant = await app.catalog.createVariant(
          session: app.session!,
          sellableProductId: juice.id,
          nameEn: 'Large',
          nameSi: 'විශාල',
          sellingPriceCents: 40000,
        );
      }, lang: 'si');
      await search(tester, 'lime juice');
      await tester.tap(find.byType(ProductTile));
      await tester.pumpAndSettle();
      await tester.tap(find.text('විශාල'));
      await tester.pumpAndSettle();
      expect(app.cart.single.variant?.id, variant);
      await tester.tap(find.byTooltip('වැඩි කරන්න'));
      await tester.pumpAndSettle();
      expect(app.cart.single.lineTotalCents, 80000);
      for (var i = 0; i < 2; i++) {
        await tester.tap(find.byTooltip('අඩු කරන්න'));
        await tester.pumpAndSettle();
      }
      expect(app.cart, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}
