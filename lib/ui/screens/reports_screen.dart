import 'package:drift/drift.dart' show OrderingTerm;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../../app_state.dart';
import '../../core/colombo_time.dart';
import '../../core/money.dart';
import '../../data/db/app_database.dart';
import '../theme/app_theme.dart';
import '../widgets/workspace_widgets.dart';

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  Map<String, int>? cash;
  Map<String, int>? profit;
  int salesCount = 0;
  int todayCents = 0;
  int todayBills = 0;
  int refundCents = 0;
  int pendingSync = 0;
  String? lastSync;
  List<Sale> recent = [];
  List<(StockCount, String)> variances = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    if (app.openShift != null) {
      cash = await app.shifts.cashSummary(app.openShift!.id);
    } else {
      cash = null;
    }
    final today = ColomboTime.businessDate();
    final sales = await app.db.select(app.db.sales).get();
    final originals = sales
        .where((s) => s.status == 'committed' && s.refundOfSaleId == null)
        .toList();
    final refundRows = sales
        .where((s) => s.refundOfSaleId != null || s.status == 'refunded')
        .toList();
    final todaySales =
        originals.where((s) => s.businessDate == today).toList();
    final pending = await app.syncQueue.pending();
    final counts =
        await (app.db.select(app.db.stockCounts)
              ..orderBy([(c) => OrderingTerm.desc(c.createdAt)])
              ..limit(30))
            .get();
    final products = await app.db.select(app.db.products).get();
    final byId = {for (final p in products) p.id: p};
    final recentSales = [...originals, ...refundRows]
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

    Map<String, int>? profitMap;
    if (app.session != null) {
      profitMap = await app.inventory.profitReport(
        shopId: app.session!.shop.id,
        businessDate: today,
      );
    }

    if (!mounted) return;
    setState(() {
      salesCount = originals.length;
      todayCents = todaySales.fold(0, (a, s) => a + s.totalCents);
      todayBills = todaySales.length;
      refundCents = refundRows.fold(0, (a, s) => a + s.totalCents.abs());
      pendingSync = pending.length;
      lastSync = app.syncClient.lastSyncAt;
      recent = recentSales.take(12).toList();
      profit = profitMap;
      variances = [
        for (final c in counts.where((c) => c.varianceQty != 0).take(10))
          (
            c,
            byId[c.productId] == null
                ? c.productId
                : app.s.productName(
                    byId[c.productId]!.nameSi,
                    byId[c.productId]!.nameEn,
                  ),
          ),
      ];
    });
  }

  Future<void> _closeShift() async {
    final app = context.read<AppState>();
    final s = app.s;
    if (app.openShift == null) return;
    final summary = cash ?? await app.shifts.cashSummary(app.openShift!.id);
    final expected = summary['expected'] ?? 0;

    // Step 1: count the drawer first — do not reveal expected yet.
    final countCtrl = TextEditingController();
    final counted = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.countDrawerFirst),
        content: TextField(
          controller: countCtrl,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: s.countedCashLabel,
            prefixText: '${s.rs} ',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: () {
              final text = countCtrl.text.trim();
              if (text.isEmpty) return;
              Navigator.pop(ctx, Money.parse(text).cents);
            },
            child: Text(s.continueLabel),
          ),
        ],
      ),
    );
    if (counted == null || !mounted) return;

    final variance = counted - expected;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.closeShiftReview),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _row(s.openingCash, Money(summary['opening']!).lkrLabel),
            _row(s.cashSales, Money(summary['cashSales']!).lkrLabel),
            _row(s.refunds, Money(summary['cashRefunds']!).lkrLabel),
            _row(s.cashIn, Money(summary['cashIn']!).lkrLabel),
            _row(s.cashOut, Money(summary['cashOut']!).lkrLabel),
            const Divider(height: 20),
            _row(s.expectedDrawer, Money(expected).lkrLabel, emphasized: true),
            _row(s.countedCashLabel, Money(counted).lkrLabel, emphasized: true),
            _row(
              s.differenceLabel(Money(variance).lkrLabel),
              Money(variance).lkrLabel,
              emphasized: true,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(s.confirmCloseShift),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    final closed = await app.shifts.close(
      session: app.session!,
      shiftId: app.openShift!.id,
      countedCashCents: counted,
    );
    app.openShift = null;
    app.flashOk(
      s.shiftClosed(
        Money(closed.expectedCashCents!).lkrLabel,
        Money(closed.cashVarianceCents!).lkrLabel,
      ),
    );
    if (mounted) await _load();
  }

  Future<void> _sync() async {
    final app = context.read<AppState>();
    final ok = await app.syncClient.pushPending();
    app.flashOk(
      ok ? app.s.syncOk : app.s.syncFail('${app.syncClient.lastError}'),
    );
    if (mounted) await _load();
  }

  Future<void> _cashMove(String type) async {
    final app = context.read<AppState>();
    final s = app.s;
    if (app.session?.isOwner != true) {
      app.flashError(s.ownerOnlyReceive);
      return;
    }
    if (app.openShift == null) {
      app.flashError(s.shiftRequired);
      return;
    }
    final amountCtrl = TextEditingController();
    final reasonCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(type == 'in' ? s.cashIn : s.cashOut),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: amountCtrl,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: s.amountRs),
            ),
            TextField(
              controller: reasonCtrl,
              decoration: InputDecoration(labelText: s.reason),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(s.save),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final cents = Money.lkr(num.parse(amountCtrl.text.trim())).cents;
    await app.shifts.cashInOut(
      session: app.session!,
      shiftId: app.openShift!.id,
      type: type,
      amountCents: cents,
      reason: reasonCtrl.text.trim(),
    );
    app.flashOk(s.save);
    if (mounted) await _load();
  }

  Future<void> _refundSale(Sale sale) async {
    final app = context.read<AppState>();
    final s = app.s;
    if (app.session?.isOwner != true) return;
    if (app.openShift == null) {
      app.flashError(s.noShift);
      return;
    }
    final prior = await (app.db.select(app.db.sales)
          ..where((row) => row.refundOfSaleId.equals(sale.id)))
        .get();
    final already = prior.fold<int>(0, (a, r) => a + r.totalCents.abs());
    final maxRefund = sale.totalCents - already;
    if (maxRefund <= 0) {
      app.flashError(s.isSi ? 'සම්පූර්ණ ආපසු කර ඇත' : 'Already fully refunded');
      return;
    }
    final costs = await (app.db.select(app.db.saleIngredientCosts)
          ..where((c) => c.saleId.equals(sale.id)))
        .get();
    final consumed = <String, int>{};
    for (final c in costs) {
      consumed[c.stockItemId] = (consumed[c.stockItemId] ?? 0) + c.qty;
    }
    final priorReturn = <String, int>{};
    for (final r in prior) {
      final rows = await (app.db.select(app.db.saleIngredientCosts)
            ..where((c) => c.saleId.equals(r.id)))
          .get();
      for (final c in rows) {
        priorReturn[c.stockItemId] =
            (priorReturn[c.stockItemId] ?? 0) + c.qty;
      }
    }
    final products = await app.db.select(app.db.products).get();
    final byId = {for (final p in products) p.id: p};

    final amountCtrl = TextEditingController(
      text: Money(maxRefund).changeRupees,
    );
    var returnStock = false;
    final returnQty = <String, int>{
      for (final e in consumed.entries)
        e.key: (e.value - (priorReturn[e.key] ?? 0)).clamp(0, e.value),
    };
    final refundOpId = const Uuid().v4();
    if (!mounted) return;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(s.isSi ? 'ආපසු ගෙවීම' : 'Refund ${sale.billNumber}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: amountCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: s.isSi ? 'ආපසු මුදල' : 'Refund amount',
                    prefixText: '${s.rs} ',
                    helperText: s.isSi
                        ? 'උපරිම ${Money(maxRefund).lkrLabel}'
                        : 'Max ${Money(maxRefund).lkrLabel}',
                  ),
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    s.isSi ? 'තොගය ආපසු' : 'Return stock to inventory',
                  ),
                  subtitle: Text(
                    s.isSi
                        ? 'අක්‍රිය = ආහාරය අතහැර තොගය තබා ගනී'
                        : 'Off = discard served food; stock stays consumed',
                    style: const TextStyle(fontSize: 12, color: AppTheme.muted),
                  ),
                  value: returnStock,
                  onChanged: (v) => setLocal(() => returnStock = v),
                ),
                if (returnStock)
                  for (final e in returnQty.entries)
                    if (e.value > 0)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          '${byId[e.key] == null ? e.key : s.productName(byId[e.key]!.nameSi, byId[e.key]!.nameEn)}: ${e.value}',
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(s.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(s.isSi ? 'ආපසු' : 'Refund'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    try {
      final cents = Money.lkr(num.parse(amountCtrl.text.trim())).cents;
      await app.sales.refund(
        session: app.session!,
        originalSaleId: sale.id,
        refundCents: cents,
        shiftId: app.openShift!.id,
        returnToStockQty: returnStock
            ? {
                for (final e in returnQty.entries)
                  if (e.value > 0) e.key: e.value,
              }
            : const {},
        refundOperationId: refundOpId,
      );
      if (!mounted) return;
      app.flashOk(s.isSi ? 'ආපසු ගෙවීම සාර්ථකයි' : 'Refund recorded');
      await _load();
    } catch (e) {
      if (!mounted) return;
      app.flashError(e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final s = app.s;
    return RefreshIndicator(
      onRefresh: _load,
      child: LayoutBuilder(
        builder: (context, bounds) => ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.all(bounds.maxWidth < 600 ? 18 : 30),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1280),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    WorkspaceHeading(
                      title: s.reportsTitle,
                      subtitle: s.isSi
                          ? 'විකුණුම්, මුදල් සහ තොග වෙනස්කම් එකම තැනකින්.'
                          : 'A clear view of sales, cash, and stock reconciliation.',
                      action: OutlinedButton.icon(
                        onPressed: _load,
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        label: Text(s.refresh),
                      ),
                    ),
                    if (app.lastError?.isNotEmpty == true)
                      WorkspaceNotice(message: app.lastError!, error: true),
                    if (app.lastSuccess?.isNotEmpty == true)
                      WorkspaceNotice(message: app.lastSuccess!),
                    LayoutBuilder(
                      builder: (context, box) {
                        final columns = box.maxWidth >= 1000
                            ? 4
                            : box.maxWidth >= 440
                            ? 2
                            : 1;
                        final width =
                            (box.maxWidth - 16 * (columns - 1)) / columns;
                        return Wrap(
                          spacing: 16,
                          runSpacing: 16,
                          children: [
                            SizedBox(
                              width: width,
                              child: _tile(
                                s.totalToday,
                                Money(todayCents).lkrLabel,
                                AppTheme.berry,
                                Icons.payments_outlined,
                              ),
                            ),
                            SizedBox(
                              width: width,
                              child: _tile(
                                s.billsToday,
                                '$todayBills',
                                AppTheme.mint,
                                Icons.receipt_long_outlined,
                              ),
                            ),
                            SizedBox(
                              width: width,
                              child: _tile(
                                s.refunds,
                                Money(refundCents).lkrLabel,
                                const Color(0xFF9262A3),
                                Icons.assignment_return_outlined,
                              ),
                            ),
                            SizedBox(
                              width: width,
                              child: _tile(
                                s.pendingSync,
                                '$pendingSync',
                                const Color(0xFFB47724),
                                Icons.cloud_upload_outlined,
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 24),
                    if (profit != null)
                      WorkspacePanel(
                        title: s.isSi ? 'ලාභ සාරාංශය (දළ)' : 'Gross profit (today)',
                        icon: Icons.trending_up_rounded,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _row(
                              s.isSi ? 'ආදායම' : 'Revenue',
                              Money(profit!['revenueCents'] ?? 0).lkrLabel,
                            ),
                            _row(
                              s.isSi ? 'ආපසු ගෙවීම්' : 'Refunds',
                              Money(profit!['refundCents'] ?? 0).lkrLabel,
                            ),
                            _row(
                              s.isSi ? 'විකුණුම් පිරිවැය (COGS)' : 'Cost of goods sold',
                              Money(profit!['cogsCents'] ?? 0).lkrLabel,
                            ),
                            _row(
                              s.isSi ? 'දළ ලාභය' : 'Gross profit',
                              Money(profit!['grossProfitCents'] ?? 0).lkrLabel,
                            ),
                            _row(
                              s.isSi ? 'නාස්ති පිරිවැය' : 'Waste cost',
                              Money(profit!['wasteCostCents'] ?? 0).lkrLabel,
                            ),
                            _row(
                              s.isSi ? 'තොග වටිනාකම' : 'Stock value',
                              Money(profit!['stockValueCents'] ?? 0).lkrLabel,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              s.isSi
                                  ? 'ශුද්ධ ලාභය පෙන්වන්නේ මෙහෙයුම් වියදම් ඇති විට පමණි.'
                                  : 'Net profit is shown only when operating expenses are recorded.',
                              style: const TextStyle(
                                color: AppTheme.muted,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (profit != null) const SizedBox(height: 24),
                    LayoutBuilder(
                      builder: (context, box) {
                        final cashPanel = WorkspacePanel(
                          title: s.isSi ? 'ශිෆ්ට් මුදල්' : 'Shift cash',
                          icon: Icons.account_balance_wallet_outlined,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (cash != null) ...[
                                _row(
                                  s.openingCash,
                                  Money(cash!['opening']!).lkrLabel,
                                ),
                                _row(
                                  s.cashSales,
                                  Money(cash!['cashSales']!).lkrLabel,
                                ),
                                _row(
                                  s.refunds,
                                  Money(cash!['cashRefunds']!).lkrLabel,
                                ),
                                _row(
                                  s.cashIn,
                                  Money(cash!['cashIn']!).lkrLabel,
                                ),
                                _row(
                                  s.cashOut,
                                  Money(cash!['cashOut']!).lkrLabel,
                                ),
                                if ((cash!['qrSales'] ?? 0) > 0)
                                  _row(
                                    s.legacyQrSales,
                                    Money(cash!['qrSales']!).lkrLabel,
                                  ),
                                const Divider(height: 28),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AppTheme.mint.withValues(
                                      alpha: 0.06,
                                    ),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: _row(
                                    s.expectedDrawer,
                                    Money(cash!['expected']!).lkrLabel,
                                    emphasized: true,
                                  ),
                                ),
                              ] else
                                _empty(
                                  Icons.lock_clock_outlined,
                                  s.shiftClosedLabel,
                                ),
                              const SizedBox(height: 18),
                              Wrap(
                                spacing: 10,
                                runSpacing: 10,
                                children: [
                                  OutlinedButton.icon(
                                    onPressed: app.openShift == null
                                        ? null
                                        : () => _cashMove('in'),
                                    icon: const Icon(
                                      Icons.add_rounded,
                                      size: 18,
                                    ),
                                    label: Text(s.cashIn),
                                  ),
                                  OutlinedButton.icon(
                                    onPressed: app.openShift == null
                                        ? null
                                        : () => _cashMove('out'),
                                    icon: const Icon(
                                      Icons.remove_rounded,
                                      size: 18,
                                    ),
                                    label: Text(s.cashOut),
                                  ),
                                  OutlinedButton(
                                    onPressed: app.openShift == null
                                        ? null
                                        : _closeShift,
                                    child: Text(s.closeShift),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        );
                        final syncPanel = WorkspacePanel(
                          title: s.isSi
                              ? 'විකුණුම් සහ සමමුහුර්තය'
                              : 'Sales & synchronization',
                          icon: Icons.cloud_sync_outlined,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _row(s.salesCount, '$salesCount'),
                              _row(s.pendingSync, '$pendingSync'),
                              const Divider(height: 24),
                              Text(
                                s.lastSync,
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: AppTheme.muted,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                lastSync ?? s.none,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 24),
                              FilledButton.icon(
                                onPressed: _sync,
                                icon: const Icon(Icons.sync_rounded, size: 19),
                                label: Text(s.syncNow),
                              ),
                            ],
                          ),
                        );
                        if (box.maxWidth < 850)
                          return Column(
                            children: [
                              cashPanel,
                              const SizedBox(height: 18),
                              syncPanel,
                            ],
                          );
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(flex: 3, child: cashPanel),
                            const SizedBox(width: 18),
                            Expanded(flex: 2, child: syncPanel),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 24),
                    WorkspacePanel(
                      title: s.recentSales,
                      icon: Icons.receipt_long_outlined,
                      child: recent.isEmpty
                          ? _empty(
                              Icons.receipt_long_outlined,
                              s.isSi
                                  ? 'තවම විකුණුම් නැත'
                                  : 'No sales to show yet',
                            )
                          : Column(
                              children: [
                                for (final sale in recent)
                                  InkWell(
                                    onTap: sale.refundOfSaleId == null &&
                                            sale.status == 'committed' &&
                                            app.session?.isOwner == true
                                        ? () => _refundSale(sale)
                                        : null,
                                    child: _entry(
                                      title: sale.billNumber,
                                      subtitle:
                                          '${sale.paymentType == 'cash'
                                              ? s.cash
                                              : sale.paymentType == 'qr'
                                              ? s.qr
                                              : sale.paymentType} · ${sale.businessDate}'
                                          '${sale.refundOfSaleId == null && app.session?.isOwner == true ? (s.isSi ? ' · ආපසු' : ' · Tap to refund') : ''}',
                                      value: Money(sale.totalCents).lkrLabel,
                                      icon: sale.totalCents < 0
                                          ? Icons.undo_outlined
                                          : Icons.receipt_outlined,
                                      color: sale.totalCents < 0
                                          ? AppTheme.berry
                                          : AppTheme.ink,
                                    ),
                                  ),
                              ],
                            ),
                    ),
                    const SizedBox(height: 24),
                    WorkspacePanel(
                      title: s.variances,
                      icon: Icons.fact_check_outlined,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            s.investigateHint,
                            style: const TextStyle(
                              fontSize: 13,
                              height: 1.6,
                              color: AppTheme.muted,
                            ),
                          ),
                          const SizedBox(height: 16),
                          if (variances.isEmpty)
                            _empty(Icons.fact_check_outlined, s.noVariances)
                          else
                            for (final pair in variances)
                              _entry(
                                title: pair.$2,
                                subtitle:
                                    '${pair.$1.expectedQty} → ${pair.$1.measuredQty}',
                                value:
                                    '${pair.$1.varianceQty > 0 ? '+' : ''}${pair.$1.varianceQty}',
                                icon: Icons.inventory_2_outlined,
                                color: const Color(0xFFB47724),
                              ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tile(String label, String value, Color color, IconData icon) =>
      Container(
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: AppTheme.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: const TextStyle(
                      fontSize: 14,
                      color: AppTheme.muted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.07),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(icon, color: color, size: 21),
                ),
              ],
            ),
            const SizedBox(height: 18),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                  color: color,
                  letterSpacing: -0.5,
                ),
              ),
            ),
          ],
        ),
      );

  Widget _row(String label, String value, {bool emphasized = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: LayoutBuilder(
      builder: (context, box) {
        final labelWidget = Text(
          label,
          style: TextStyle(
            fontSize: 14,
            color: emphasized ? AppTheme.mint : AppTheme.muted,
            fontWeight: emphasized ? FontWeight.w700 : FontWeight.w400,
          ),
        );
        final valueWidget = Text(
          value,
          style: TextStyle(
            fontSize: emphasized ? 20 : 15,
            fontWeight: FontWeight.w700,
            color: emphasized ? AppTheme.mint : AppTheme.ink,
          ),
        );
        if (box.maxWidth < 360)
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [labelWidget, const SizedBox(height: 5), valueWidget],
          );
        return Row(
          children: [
            Expanded(child: labelWidget),
            const SizedBox(width: 20),
            Flexible(child: valueWidget),
          ],
        );
      },
    ),
  );

  Widget _empty(IconData icon, String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 18),
    child: Row(
      children: [
        Icon(icon, size: 28, color: AppTheme.muted),
        const SizedBox(width: 14),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(color: AppTheme.muted, height: 1.5),
          ),
        ),
      ],
    ),
  );

  Widget _entry({
    required String title,
    required String subtitle,
    required String value,
    required IconData icon,
    required Color color,
  }) => Container(
    padding: const EdgeInsets.symmetric(vertical: 15),
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: AppTheme.border)),
    ),
    child: LayoutBuilder(
      builder: (context, box) {
        final description = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 5),
            Text(
              subtitle,
              style: const TextStyle(fontSize: 12, color: AppTheme.muted),
            ),
          ],
        );
        final amount = Text(
          value,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w800,
            color: color,
          ),
        );
        if (box.maxWidth < 400)
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [description, const SizedBox(height: 10), amount],
          );
        return Row(
          children: [
            Icon(icon, color: AppTheme.muted, size: 21),
            const SizedBox(width: 14),
            Expanded(child: description),
            const SizedBox(width: 20),
            Flexible(child: amount),
          ],
        );
      },
    ),
  );
}
