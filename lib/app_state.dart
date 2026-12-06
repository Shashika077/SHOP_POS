import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'data/db/app_database.dart';
import 'l10n/app_strings.dart';
import 'services/auth_service.dart';
import 'services/calendar_service.dart';
import 'services/catalog_service.dart';
import 'services/demo_seed.dart';
import 'services/forecast_service.dart';
import 'services/inventory_service.dart';
import 'services/receipt_service.dart';
import 'services/sales_service.dart';
import 'services/shift_service.dart';
import 'services/stock_service.dart';
import 'services/sync_client.dart';
import 'services/sync_queue.dart';

class AppState extends ChangeNotifier {
  late final AppDatabase db;
  late final SyncQueue syncQueue;
  late final AuthService auth;
  late final StockService stock;
  late final CatalogService catalog;
  late final InventoryService inventory;
  late final SalesService sales;
  late final ShiftService shifts;
  late final ReceiptService receipts;
  late final SyncClient syncClient;
  late final ForecastService forecast;
  late final CalendarService calendar;

  AuthSession? session;
  Shift? openShift;
  final List<CartItem> cart = [];
  String? lastError;
  String? lastSuccess;
  String? lastSaleId;
  bool ready = false;
  PrinterAdapter printer = NullPrinterAdapter();
  AppLang lang = AppLang.si;

  AppStrings get s => AppStrings(lang);
  bool get isPracticeShop => session?.shop.mode != 'live';

  String get shopDisplayName {
    final shop = session?.shop;
    if (shop == null) return 'Cools Spot';
    return lang == AppLang.si ? shop.nameSi : shop.name;
  }

  String? get shopLogoPath => session?.shop.logoPath;

  Future<void> init({AppDatabase? database}) async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString('app_lang');
    if (saved == 'en') lang = AppLang.en;
    if (saved == 'si') lang = AppLang.si;

    db = database ?? AppDatabase();
    syncQueue = SyncQueue(db);
    auth = AuthService(db);
    stock = StockService(db, syncQueue);
    catalog = CatalogService(db, syncQueue);
    inventory = InventoryService(db, syncQueue);
    sales = SalesService(db, syncQueue);
    shifts = ShiftService(db, syncQueue);
    receipts = ReceiptService(db);
    syncClient = SyncClient(db, syncQueue);
    forecast = ForecastService(db, syncQueue);
    calendar = CalendarService(db, syncQueue);

    final deviceId = await _ensureDeviceId();
    final platform = Platform.isAndroid ? 'android' : 'windows';
    await seedDemoShop(db, deviceId: deviceId, platform: platform);
    ready = true;
    notifyListeners();
  }

  Future<void> setLang(AppLang value) async {
    lang = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('app_lang', value == AppLang.en ? 'en' : 'si');
    notifyListeners();
  }

  void toggleLang() => setLang(lang == AppLang.si ? AppLang.en : AppLang.si);

  Future<String> _ensureDeviceId() async {
    final meta = await (db.select(
      db.appMeta,
    )..where((m) => m.key.equals('device_id'))).getSingleOrNull();
    if (meta != null) return meta.value;
    return const Uuid().v4();
  }

  Future<void> signIn(String pin) async {
    try {
      session = await auth.signIn(pin: pin);
      openShift = await shifts.currentOpen(session!.shop.id);
      lastError = null;
      lastSuccess = s.welcome(session!.user.displayName);
    } catch (e) {
      lastError = e.toString();
      session = null;
    }
    notifyListeners();
  }

  void signOut() {
    session = null;
    openShift = null;
    cart.clear();
    // Keep lastSaleId so staff can reprint after a brief sign-out on the same device.
    notifyListeners();
  }

  Future<void> ensureShift(int floatCents) async {
    if (session == null) return;
    openShift = await shifts.open(
      session: session!,
      openingFloatCents: floatCents,
    );
    notifyListeners();
  }

  void rememberSale(String saleId) {
    lastSaleId = saleId;
    notifyListeners();
  }

  /// Push pending events once. Returns true when the server accepted them.
  Future<bool> syncNow() async {
    final ok = await syncClient.pushPending();
    notifyListeners();
    return ok;
  }

  void addToCart(CartItem item) {
    cart.add(item);
    notifyListeners();
  }

  void clearCart() {
    cart.clear();
    notifyListeners();
  }

  void updateCartQuantity(CartItem item, int quantity) {
    if (!cart.contains(item)) return;
    if (quantity <= 0) {
      cart.remove(item);
    } else {
      item.quantity = quantity;
    }
    notifyListeners();
  }

  void flashError(String msg) {
    lastError = msg;
    lastSuccess = null;
    notifyListeners();
  }

  void flashOk(String msg) {
    lastSuccess = msg;
    lastError = null;
    notifyListeners();
  }
}
