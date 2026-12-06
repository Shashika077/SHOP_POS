import 'dart:math';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../core/colombo_time.dart';
import '../data/db/app_database.dart';
import 'auth_service.dart';
import 'sync_queue.dart';

const _uuid = Uuid();
const fishBunSku = 'fish_bun';

class DemandForecastView {
  final String stage; // collecting | weekday_ready | checking_accuracy | recommended
  final int tradingDays;
  final String? latestRecordDate;
  final int comparableWeekdays;
  final int soldOutDays;
  final int comparisonDays;
  final double? maeWeekday;
  final double? maeMl;
  final int? weekdayEstimate;
  final int? mlEstimate;
  final int? predicted;
  final String recommended; // weekday_baseline | ml_model
  final bool carryoverMissing;
  final int? leftoverBuns;
  final int? orderSuggestion;
  final String nextActionSi;
  final String nextActionEn;
  final String targetDate;
  final bool shopClosedTomorrow;
  final List<String> skippedClosedDates;

  const DemandForecastView({
    required this.stage,
    required this.tradingDays,
    required this.latestRecordDate,
    required this.comparableWeekdays,
    required this.soldOutDays,
    required this.comparisonDays,
    required this.maeWeekday,
    required this.maeMl,
    required this.weekdayEstimate,
    required this.mlEstimate,
    required this.predicted,
    required this.recommended,
    required this.carryoverMissing,
    required this.leftoverBuns,
    required this.orderSuggestion,
    required this.nextActionSi,
    required this.nextActionEn,
    required this.targetDate,
    required this.shopClosedTomorrow,
    required this.skippedClosedDates,
  });
}

class ForecastService {
  final AppDatabase db;
  final SyncQueue sync;
  ForecastService(this.db, this.sync);

  static const minMlComparisons = 8;
  static const mlMargin = 0.05;

  Future<void> rebuildFishBunHistory(AuthSession session) async {
    // Demo/practice shops must not advance live forecast progress.
    if (session.shop.mode == 'demo') return;

    final products = await (db.select(db.products)
          ..where((p) => p.sku.equals(fishBunSku)))
        .get();
    if (products.isEmpty) return;
    final productIds = products.map((p) => p.id).toSet();

    final sales = await (db.select(db.sales)
          ..where((s) =>
              s.shopId.equals(session.shop.id) &
              s.status.equals('committed') &
              s.totalCents.isBiggerThanValue(0)))
        .get();
    final byDate = <String, int>{};
    for (final sale in sales) {
      final lines = await (db.select(db.saleLines)
            ..where((l) => l.saleId.equals(sale.id)))
          .get();
      var qty = 0;
      for (final line in lines) {
        if (productIds.contains(line.productId)) qty += line.quantity;
      }
      if (qty <= 0) continue;
      byDate.update(sale.businessDate, (v) => v + qty, ifAbsent: () => qty);
    }

    final closed = await (db.select(db.calendarDays)
          ..where((d) =>
              d.shopId.equals(session.shop.id) & d.status.equals('closed')))
        .get();
    final closedDates = {for (final d in closed) d.dayDate};

    await db.transaction(() async {
      await (db.delete(db.dailyProductStats)
            ..where((r) =>
                r.shopId.equals(session.shop.id) &
                r.productSku.equals(fishBunSku)))
          .go();
      for (final e in byDate.entries) {
        final isClosed = closedDates.contains(e.key);
        await db.into(db.dailyProductStats).insert(DailyProductStatsCompanion.insert(
              shopId: session.shop.id,
              productSku: fishBunSku,
              businessDate: e.key,
              unitsSold: Value(e.value),
              isClosedDay: Value(isClosed),
              isSynthetic: const Value(false),
              dayKind: Value(isClosed ? 'closed' : 'sold'),
              soldOutEarly: Value(false),
            ));
      }
      for (final d in closedDates) {
        if (byDate.containsKey(d)) continue;
        await db.into(db.dailyProductStats).insert(
              DailyProductStatsCompanion.insert(
                shopId: session.shop.id,
                productSku: fishBunSku,
                businessDate: d,
                unitsSold: const Value(null),
                isClosedDay: const Value(true),
                isSynthetic: const Value(false),
                dayKind: const Value('closed'),
              ),
            );
      }
    });
  }

  Future<int?> getLeftover(String shopId) async {
    final meta = await (db.select(db.appMeta)
          ..where((m) => m.key.equals('fish_bun_leftover_$shopId')))
        .getSingleOrNull();
    return int.tryParse(meta?.value ?? '');
  }

  Future<void> setLeftover({
    required AuthSession session,
    required int leftover,
  }) async {
    AuthService(db).requireOwner(session);
    final key = 'fish_bun_leftover_${session.shop.id}';
    final existing = await (db.select(db.appMeta)..where((m) => m.key.equals(key)))
        .getSingleOrNull();
    if (existing == null) {
      await db.into(db.appMeta).insert(AppMetaCompanion.insert(key: key, value: '$leftover'));
    } else {
      await (db.update(db.appMeta)..where((m) => m.key.equals(key)))
          .write(AppMetaCompanion(value: Value('$leftover')));
    }
    await sync.enqueueInTransaction(
      shopId: session.shop.id,
      deviceId: session.device.id,
      eventType: 'forecast_leftover',
      payload: {'sku': fishBunSku, 'leftover': leftover},
    );
  }

  /// True when the date is closed via date override or regular weekly hours.
  Future<bool> isShopClosedOn(String shopId, String dayDate) async {
    final override = await (db.select(db.calendarDays)
          ..where((d) => d.shopId.equals(shopId) & d.dayDate.equals(dayDate)))
        .getSingleOrNull();
    if (override != null) return override.status == 'closed';

    final parts = dayDate.split('-').map(int.parse).toList();
    final dt = DateTime(parts[0], parts[1], parts[2]);
    final pyWd = dt.weekday == 7 ? 6 : dt.weekday - 1;
    final weekly = await (db.select(db.shopWeeklyHours)
          ..where((h) => h.shopId.equals(shopId) & h.weekday.equals(pyWd)))
        .getSingleOrNull();
    return weekly?.isClosed ?? false;
  }

  Future<String> nextOpenBusinessDate(String shopId, {DateTime? from}) async {
    // Ensure Sunday-closed defaults exist before forecasting.
    final hours = await (db.select(db.shopWeeklyHours)
          ..where((h) => h.shopId.equals(shopId)))
        .get();
    if (hours.isEmpty) {
      for (var wd = 0; wd < 7; wd++) {
        final sunday = wd == 6;
        await db.into(db.shopWeeklyHours).insert(ShopWeeklyHoursCompanion.insert(
              shopId: shopId,
              weekday: wd,
              isClosed: Value(sunday),
              openTime: Value(sunday ? null : '09:00'),
              closeTime: Value(sunday ? null : '21:00'),
            ));
      }
    }

    var day = ColomboTime.businessDate(
      (from ?? ColomboTime.now()).add(const Duration(days: 1)),
    );
    for (var i = 0; i < 21; i++) {
      if (!await isShopClosedOn(shopId, day)) return day;
      final parts = day.split('-').map(int.parse).toList();
      final next =
          DateTime(parts[0], parts[1], parts[2]).add(const Duration(days: 1));
      day = ColomboTime.businessDate(next);
    }
    return day;
  }

  Future<DemandForecastView> buildView(AuthSession session) async {
    await rebuildFishBunHistory(session);
    final shopId = session.shop.id;
    final isDemo = session.shop.mode == 'demo';

    final target = await nextOpenBusinessDate(shopId);
    final tomorrow = ColomboTime.businessDate(
      ColomboTime.now().add(const Duration(days: 1)),
    );
    final shopClosedTomorrow = target != tomorrow;
    final skipped = <String>[];
    if (shopClosedTomorrow) {
      var d = tomorrow;
      while (d != target) {
        skipped.add(d);
        final parts = d.split('-').map(int.parse).toList();
        final next = DateTime(parts[0], parts[1], parts[2]).add(const Duration(days: 1));
        d = ColomboTime.businessDate(next);
      }
    }

    if (isDemo) {
      return DemandForecastView(
        stage: 'collecting',
        tradingDays: 0,
        latestRecordDate: null,
        comparableWeekdays: 0,
        soldOutDays: 0,
        comparisonDays: 0,
        maeWeekday: null,
        maeMl: null,
        weekdayEstimate: null,
        mlEstimate: null,
        predicted: null,
        recommended: 'weekday_baseline',
        carryoverMissing: true,
        leftoverBuns: null,
        orderSuggestion: null,
        nextActionSi: 'පුහුණු දත්ත අනාවැකි ප්‍රගතියට නොගනී — සජීවී වෙළඳසැල් දත්ත භාවිතා කරන්න',
        nextActionEn: 'Practice data does not advance forecast progress — use live shop records',
        targetDate: target,
        shopClosedTomorrow: shopClosedTomorrow,
        skippedClosedDates: skipped,
      );
    }

    final rows = await (db.select(db.dailyProductStats)
          ..where((r) =>
              r.shopId.equals(shopId) &
              r.productSku.equals(fishBunSku) &
              r.isSynthetic.equals(false)))
        .get();
    // Sales on a planned closed day are preserved but flagged for owner review.
    final closedWithSales = rows
        .where((r) => r.isClosedDay && (r.unitsSold ?? 0) > 0)
        .map((r) => r.businessDate)
        .toList();
    final before = rows
        .where((r) => r.businessDate.compareTo(target) < 0)
        .where((r) => !r.isClosedDay && r.unitsSold != null)
        .toList()
      ..sort((a, b) => a.businessDate.compareTo(b.businessDate));

    final tradingDays = before.map((r) => r.businessDate).toSet().length;
    final latest = before.isEmpty ? null : before.last.businessDate;
    final dartWd = DateTime.parse(target).weekday; // 1=Mon..7=Sun
    final pyWd = dartWd == 7 ? 6 : dartWd - 1; // 0=Mon..6=Sun
    final same = before.where((r) {
      final wd = DateTime.parse(r.businessDate).weekday;
      final mapped = wd == 7 ? 6 : wd - 1;
      return mapped == pyWd;
    }).toList();
    final comparable = same.length;
    final soldOut = same.where((r) => r.soldOutEarly).length;

    int? weekdayEst;
    if (same.isNotEmpty) {
      final usable = same.where((r) => !r.soldOutEarly).isEmpty
          ? same
          : same.where((r) => !r.soldOutEarly).toList();
      final take = usable.length > 4 ? usable.sublist(usable.length - 4) : usable;
      final avg =
          take.map((r) => r.unitsSold!).reduce((a, b) => a + b) / take.length;
      weekdayEst = avg.round();
    }

    // Accuracy from saved snapshots (predictions made before target opened).
    final snaps = await (db.select(db.forecastSnapshots)
          ..where((s) =>
              s.shopId.equals(shopId) &
              s.productSku.equals(fishBunSku) &
              s.actualUnits.isNotNull()))
        .get();
    double? maeW;
    double? maeM;
    var comparisons = 0;
    if (snaps.isNotEmpty) {
      final wErr = <double>[];
      final mErr = <double>[];
      for (final s in snaps) {
        if (s.actualUnits == null) continue;
        comparisons++;
        if (s.weekdayEstimate != null) {
          wErr.add((s.weekdayEstimate! - s.actualUnits!).abs().toDouble());
        }
        if (s.mlEstimate != null) {
          mErr.add((s.mlEstimate! - s.actualUnits!).abs().toDouble());
        }
      }
      if (wErr.isNotEmpty) maeW = wErr.reduce((a, b) => a + b) / wErr.length;
      if (mErr.isNotEmpty) maeM = mErr.reduce((a, b) => a + b) / mErr.length;
    }

    // Local POS does not run Ridge offline; ML estimate comes only from
    // previously synced snapshots. Weekday remains the default.
    int? mlEst;
    for (final s in snaps.reversed) {
      if (s.targetDate == target && s.mlEstimate != null) {
        mlEst = s.mlEstimate;
        break;
      }
    }

    var recommended = 'weekday_baseline';
    if (mlEst != null &&
        maeM != null &&
        maeW != null &&
        comparisons >= minMlComparisons &&
        maeM < maeW * (1.0 - mlMargin)) {
      recommended = 'ml_model';
    }

    final predicted = recommended == 'ml_model' ? mlEst : weekdayEst;
    final leftover = await getLeftover(shopId);
    final carryoverMissing = leftover == null;
    int? order;
    if (!carryoverMissing && predicted != null && leftover != null) {
      order = max(0, predicted - leftover);
    }

    String stage;
    if (tradingDays < 4 || comparable < 2) {
      stage = 'collecting';
    } else if (comparisons >= minMlComparisons) {
      stage = 'recommended';
    } else if (comparisons > 0) {
      stage = 'checking_accuracy';
    } else {
      stage = 'weekday_ready';
    }

    String nextSi;
    String nextEn;
    if (shopClosedTomorrow) {
      nextSi = 'හෙට වසා ඇත — ඊළඟ විවෘත දිනය $target සඳහා අනාවැකිය';
      nextEn = 'Shop closed tomorrow — forecasting next open day ($target)';
    } else if (carryoverMissing && predicted != null) {
      nextSi = 'හෙටට ඉතිරි හොඳ බනිස් ගණන ඇතුල් කරන්න (ඇස්තමේන්තුව $predicted)';
      nextEn = 'Enter leftover buns still good for tomorrow (estimated demand $predicted)';
    } else if (stage == 'collecting') {
      nextSi = 'සැබෑ වෙළඳ දින $tradingDaysක් සටහන් වී ඇත — තවත් දින එකතු කරන්න';
      nextEn = '$tradingDays real trading days recorded — keep collecting';
    } else if (stage == 'weekday_ready') {
      nextSi =
          'සටහන් වූ සමාන දින $comparableක් ඇත — ඊළඟ එම සතියේ දිනය ඇස්තමේන්තු කරන්න';
      nextEn =
          'We have $comparable recorded comparable days to estimate this weekday';
      if (soldOut > 0) {
        nextSi += ' (වේලාසනින් අවසන් $soldOut)';
        nextEn += ' ($soldOut sold out early)';
      }
    } else if (stage == 'checking_accuracy') {
      nextSi = 'පුරෝකථන දින $comparisonsක් පරීක්ෂා කළා';
      nextEn = 'Checked $comparisons prediction day(s)';
      if (maeW != null) {
        nextSi += '; සාමාන්‍ය දෝෂය ${maeW.toStringAsFixed(1)}';
        nextEn += '; average error ${maeW.toStringAsFixed(1)} buns';
      }
    } else {
      nextSi = recommended == 'ml_model'
          ? 'ML වඩා හොඳින් ක්‍රියා කළා — ඔබට අවසන් ඇණවුම තෝරන්න'
          : 'සතියේ දින ඇස්තමේන්තුව නිර්දේශ කරමු — ඔබට අවසන් ඇණවුම තෝරන්න';
      nextEn = recommended == 'ml_model'
          ? 'ML has performed better — you still choose the final order'
          : 'Weekday estimate is recommended — you still choose the final order';
    }
    if (closedWithSales.isNotEmpty) {
      nextSi +=
          ' · වසා ඇති දිනවල විකුණුම්: ${closedWithSales.join(', ')} — සමාලෝචනය කරන්න';
      nextEn +=
          ' · Sales on closed day(s) ${closedWithSales.join(', ')} — review';
    }

    // Save immutable snapshot for tomorrow before open (once per target).
    await _ensureSnapshot(
      session: session,
      targetDate: target,
      weekdayEstimate: weekdayEst,
      mlEstimate: mlEst,
    );
    await _fillActuals(session);

    return DemandForecastView(
      stage: stage,
      tradingDays: tradingDays,
      latestRecordDate: latest,
      comparableWeekdays: comparable,
      soldOutDays: soldOut,
      comparisonDays: comparisons,
      maeWeekday: maeW,
      maeMl: maeM,
      weekdayEstimate: weekdayEst,
      mlEstimate: mlEst,
      predicted: predicted,
      recommended: recommended,
      carryoverMissing: carryoverMissing,
      leftoverBuns: leftover,
      orderSuggestion: order,
      nextActionSi: nextSi,
      nextActionEn: nextEn,
      targetDate: target,
      shopClosedTomorrow: shopClosedTomorrow,
      skippedClosedDates: skipped,
    );
  }

  Future<void> _ensureSnapshot({
    required AuthSession session,
    required String targetDate,
    required int? weekdayEstimate,
    required int? mlEstimate,
  }) async {
    final today = ColomboTime.businessDate();
    if (today.compareTo(targetDate) >= 0) return;
    final existing = await (db.select(db.forecastSnapshots)
          ..where((s) =>
              s.shopId.equals(session.shop.id) &
              s.productSku.equals(fishBunSku) &
              s.targetDate.equals(targetDate)))
        .get();
    if (existing.isNotEmpty) return; // immutable once saved
    await db.into(db.forecastSnapshots).insert(ForecastSnapshotsCompanion.insert(
          id: _uuid.v4(),
          shopId: session.shop.id,
          productSku: fishBunSku,
          targetDate: targetDate,
          savedOnDate: today,
          weekdayEstimate: Value(weekdayEstimate),
          mlEstimate: Value(mlEstimate),
          createdAt: ColomboTime.now(),
        ));
  }

  Future<void> _fillActuals(AuthSession session) async {
    final open = await (db.select(db.forecastSnapshots)
          ..where((s) =>
              s.shopId.equals(session.shop.id) &
              s.productSku.equals(fishBunSku) &
              s.actualUnits.isNull()))
        .get();
    for (final snap in open) {
      final row = await (db.select(db.dailyProductStats)
            ..where((r) =>
                r.shopId.equals(session.shop.id) &
                r.productSku.equals(fishBunSku) &
                r.businessDate.equals(snap.targetDate)))
          .getSingleOrNull();
      if (row?.unitsSold == null) continue;
      // Only fill after the target day has passed.
      if (ColomboTime.businessDate().compareTo(snap.targetDate) <= 0) continue;
      await (db.update(db.forecastSnapshots)..where((s) => s.id.equals(snap.id)))
          .write(ForecastSnapshotsCompanion(actualUnits: Value(row!.unitsSold)));
    }
  }
}
