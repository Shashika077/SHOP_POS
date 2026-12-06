import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'tables.dart';

part 'app_database.g.dart';

@DriftDatabase(tables: [
  Shops,
  Devices,
  Users,
  Products,
  ProductVariants,
  RecipeIngredients,
  Packs,
  BarcodeMaps,
  StockBalances,
  ScoopConfigs,
  Recipes,
  JuiceBatches,
  Suppliers,
  StockPurchases,
  StockBatches,
  StockAdjustments,
  Shifts,
  Sales,
  SaleLines,
  StockReceipts,
  StockReceiptLines,
  StockMovements,
  CashMovements,
  StockCounts,
  SyncEvents,
  PriceHistory,
  AppMeta,
  DailyProductStats,
  ForecastSnapshots,
  ShopWeeklyHours,
  CalendarDays,
  CalendarNotes,
  CalendarReminders,
  CalendarReminderCompletions,
  ShopCategories,
  UnitConversions,
  SaleIngredientCosts,
])
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor]) : super(executor ?? _openConnection());

  @override
  int get schemaVersion => 5;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await m.createAll();
        },
        onUpgrade: (m, from, to) async {
          if (from < 2) {
            await m.addColumn(products, products.photoPath);
            await m.addColumn(products, products.description);
            await m.addColumn(products, products.kind);
            await m.addColumn(products, products.baseUnit);
            await m.addColumn(products, products.trackStock);
            await m.addColumn(products, products.reorderLevel);
            await m.createTable(productVariants);
            await m.createTable(recipeIngredients);
            await m.createTable(suppliers);
            await m.createTable(stockPurchases);
            await m.createTable(stockBatches);
            await m.createTable(stockAdjustments);
            await customStatement(
              "UPDATE products SET kind = CASE WHEN is_sellable = 1 THEN 'sellable' ELSE 'stock' END "
              "WHERE kind IS NULL OR kind = '' OR kind = 'sellable'",
            );
            await customStatement(
              "UPDATE products SET kind = 'stock' WHERE is_sellable = 0",
            );
            await customStatement(
              "UPDATE products SET base_unit = stock_unit WHERE base_unit IS NULL OR base_unit = '' OR base_unit = 'piece'",
            );
            await customStatement(
              "UPDATE products SET base_unit = stock_unit",
            );
          }
          if (from < 3) {
            await m.addColumn(shops, shops.logoPath);
          }
          if (from < 4) {
            await m.createTable(dailyProductStats);
            await m.createTable(forecastSnapshots);
            await m.createTable(shopWeeklyHours);
            await m.createTable(calendarDays);
            await m.createTable(calendarNotes);
            await m.createTable(calendarReminders);
            await m.createTable(calendarReminderCompletions);
          }
          if (from < 5) {
            await m.addColumn(packs, packs.packKind);
            await m.addColumn(packs, packs.isActive);
            await m.addColumn(stockBatches, stockBatches.packId);
            await m.addColumn(stockBatches, stockBatches.unitsPerPackSnapshot);
            await m.addColumn(stockBatches, stockBatches.unopenedPacks);
            await m.addColumn(stockBatches, stockBatches.receivedAt);
            await m.addColumn(stockBatches, stockBatches.expiryKnown);
            await m.addColumn(stockBatches, stockBatches.usableDaysAfterOpen);
            await m.addColumn(recipeIngredients, recipeIngredients.placeholderName);
            await m.addColumn(recipeIngredients, recipeIngredients.placeholderUnit);
            await m.addColumn(recipeIngredients, recipeIngredients.sortOrder);
            // Recreate so stock_item_id can be nullable (SQLite cannot ALTER nullability).
            await m.alterTable(TableMigration(recipeIngredients));
            await m.createTable(shopCategories);
            await m.createTable(unitConversions);
            await m.createTable(saleIngredientCosts);
            await customStatement(
              'UPDATE stock_batches SET expiry_known = 1 WHERE expiry_date IS NOT NULL',
            );
            await customStatement(
              'UPDATE stock_batches SET received_at = purchased_at WHERE received_at IS NULL',
            );
            await customStatement(
              'UPDATE products SET base_unit = stock_unit '
              "WHERE base_unit IS NULL OR base_unit = ''",
            );
          }
        },
      );

  static LazyDatabase _openConnection() {
    return LazyDatabase(() async {
      final dir = await getApplicationDocumentsDirectory();
      final file = File(p.join(dir.path, 'cools_spot.sqlite'));
      return NativeDatabase.createInBackground(file);
    });
  }

  /// In-memory DB for tests.
  static AppDatabase memory() => AppDatabase(NativeDatabase.memory());
}
