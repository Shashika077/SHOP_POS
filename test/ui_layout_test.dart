import 'package:cools_spot/app_state.dart';
import 'package:cools_spot/data/db/app_database.dart';
import 'package:cools_spot/l10n/app_strings.dart';
import 'package:cools_spot/ui/screens/home_shell.dart';
import 'package:cools_spot/ui/screens/login_screen.dart';
import 'package:cools_spot/ui/screens/sell_screen.dart';
import 'package:cools_spot/ui/theme/app_theme.dart';
import 'package:cools_spot/ui/widgets/product_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<AppState> prepare(
    WidgetTester tester,
    AppLang lang, {
    bool signedIn = false,
  }) async {
    late AppState app;
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({
        'app_lang': lang == AppLang.en ? 'en' : 'si',
      });
      app = AppState();
      await app.init(database: AppDatabase.memory());
      if (signedIn) {
        await app.signIn('1234');
        await app.ensureShift(200000);
        app.flashOk('');
      }
    });
    addTearDown(() async {
      app.dispose();
      await app.db.close();
    });
    return app;
  }

  void size(WidgetTester tester, Size viewport) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = viewport;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<void> settleData(WidgetTester tester) async {
    await tester.runAsync(
      () async => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await tester.pumpAndSettle();
  }

  Future<void> mount(WidgetTester tester, AppState app, Widget home) async {
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: app,
        child: MaterialApp(theme: AppTheme.light(), home: home),
      ),
    );
    await settleData(tester);
  }

  for (final lang in AppLang.values) {
    for (final viewport in [
      const Size(320, 568),
      const Size(390, 844),
      const Size(1440, 1000),
    ]) {
      testWidgets('Login fits ${viewport.width} in $lang', (tester) async {
        size(tester, viewport);
        final app = await prepare(tester, lang);
        await mount(tester, app, const LoginScreen());
        expect(tester.takeException(), isNull);
        final digit = find.text('1');
        await tester.ensureVisible(digit);
        await tester.tap(digit);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final lang in AppLang.values) {
    for (final viewport in [const Size(390, 844), const Size(1440, 1000)]) {
      testWidgets('Owner navigation fits ${viewport.width} in $lang', (
        tester,
      ) async {
        size(tester, viewport);
        final app = await prepare(tester, lang, signedIn: true);
        await mount(tester, app, const HomeShell());
        expect(tester.takeException(), isNull);
        for (final label in [
          app.s.navSell,
          app.s.navStock,
          app.s.navReports,
          app.s.navSettings,
          app.s.navHome,
        ]) {
          final nav = viewport.width < 1000
              ? find.descendant(
                  of: find.byType(NavigationBar),
                  matching: find.text(label),
                )
              : find.descendant(
                  of: find.byType(ListTile),
                  matching: find.text(label),
                );
          await tester.tap(nav.first);
          await settleData(tester);
          expect(
            tester.takeException(),
            isNull,
            reason: '$label at $viewport ($lang)',
          );
        }
      });
    }
  }

  testWidgets('Catalogue search, quantities and payment validation work', (
    tester,
  ) async {
    size(tester, const Size(1440, 1000));
    final app = await prepare(tester, AppLang.en, signedIn: true);
    await mount(tester, app, const Scaffold(body: SellScreen()));
    await tester.enterText(find.byType(TextField).first, 'milk toffee');
    await tester.pumpAndSettle();
    expect(find.byType(ProductTile), findsOneWidget);
    await tester.tap(find.byType(ProductTile));
    await tester.pumpAndSettle();
    expect(app.cart.length, 1);
    await tester.tap(find.byType(ProductTile));
    await tester.pumpAndSettle();
    expect(app.cart.single.quantity, 2);
    await tester.tap(find.text(app.s.takeCash).last);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    final tender = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(tender, 'invalid');
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, app.s.takeCash),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(app.cart.single.quantity, 2);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text(app.s.cancel));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'no-such-product');
    await tester.pumpAndSettle();
    expect(find.byType(ProductTile), findsNothing);
    expect(find.text('No products found'), findsOneWidget);
  });
}
