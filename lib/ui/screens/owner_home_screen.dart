import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_state.dart';
import '../../core/colombo_time.dart';
import '../../core/money.dart';
import '../../core/stock_math.dart';
import '../../data/db/app_database.dart';
import '../theme/app_theme.dart';

typedef OwnerNav = void Function(int tabIndex);

class OwnerHomeScreen extends StatefulWidget {
  final OwnerNav onNavigate;
  final VoidCallback onOpenReceive;
  final VoidCallback onOpenPrices;
  final VoidCallback onOpenCatalog;
  const OwnerHomeScreen({
    super.key,
    required this.onNavigate,
    required this.onOpenReceive,
    required this.onOpenPrices,
    required this.onOpenCatalog,
  });

  @override
  State<OwnerHomeScreen> createState() => _OwnerHomeScreenState();
}

class _OwnerHomeScreenState extends State<OwnerHomeScreen> {
  int todayCents = 0;
  int todayBills = 0;
  int pendingSync = 0;
  int varianceCount = 0;
  List<(Product, int)> lowStock = [];
  bool loading = true;
  String? loadError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    try {
      final today = ColomboTime.businessDate();
      final sales = await (app.db.select(
        app.db.sales,
      )..where((s) => s.businessDate.equals(today))).get();
      final committed = sales.where((s) => s.status == 'committed').toList();
      final pending = await app.syncQueue.pending();
      final products = await app.db.select(app.db.products).get();
      final balances = await app.db.select(app.db.stockBalances).get();
      final balanceMap = {for (final b in balances) b.productId: b.quantity};
      final low = <(Product, int)>[];
      for (final product in products) {
        if (!product.isActive || product.sku.startsWith('scoop_')) continue;
        final quantity = balanceMap[product.id] ?? 0;
        final priority = StockMath.restockPriority(quantity, product.stockUnit);
        if (priority <= 1) low.add((product, quantity));
      }
      low.sort((a, b) {
        final pa = StockMath.restockPriority(a.$2, a.$1.stockUnit);
        final pb = StockMath.restockPriority(b.$2, b.$1.stockUnit);
        if (pa != pb) return pa.compareTo(pb);
        return a.$1.nameEn.compareTo(b.$1.nameEn);
      });
      final counts = await app.db.select(app.db.stockCounts).get();
      if (!mounted) return;
      setState(() {
        todayCents = committed.fold(
          0,
          (total, sale) => total + sale.totalCents,
        );
        todayBills = committed.length;
        pendingSync = pending.length;
        lowStock = low;
        varianceCount = counts.where((count) => count.varianceQty != 0).length;
        loading = false;
        loadError = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        loading = false;
        loadError = error.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final s = app.s;
    final shiftOpen = app.openShift != null;
    return RefreshIndicator(
      onRefresh: _load,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final narrow = constraints.maxWidth < 600;
          final padding = narrow ? 18.0 : 30.0;
          return ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.all(padding),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1280),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 24,
                        runSpacing: 16,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                s.isSi
                                    ? 'ඔබේ වෙළඳසැලේ සාරාංශය'
                                    : 'YOUR STORE AT A GLANCE',
                                style: const TextStyle(
                                  fontSize: 11,
                                  letterSpacing: 1.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppTheme.muted,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                s.isSi ? 'අද දවසේ සාරාංශය' : 'Store overview',
                                style: TextStyle(
                                  fontSize: narrow ? 27 : 32,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.ink,
                                  letterSpacing: -0.7,
                                ),
                              ),
                              const SizedBox(height: 7),
                              Text(
                                ColomboTime.businessDate(),
                                style: const TextStyle(
                                  fontSize: 14,
                                  color: AppTheme.muted,
                                ),
                              ),
                            ],
                          ),
                          _status(
                            shiftOpen ? s.shiftOpen : s.shiftClosedLabel,
                            shiftOpen ? AppTheme.mint : AppTheme.muted,
                            shiftOpen
                                ? Icons.check_circle_outline_rounded
                                : Icons.schedule_rounded,
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),
                      if (loading)
                        const Padding(
                          padding: EdgeInsets.only(bottom: 16),
                          child: LinearProgressIndicator(),
                        ),
                      if (loadError != null) ...[
                        _notice(
                          Icons.error_outline_rounded,
                          s.isSi
                              ? 'සාරාංශය පූරණය කළ නොහැක.'
                              : 'Could not load the store summary.',
                          AppTheme.berry,
                          action: TextButton(
                            onPressed: _load,
                            child: Text(s.refresh),
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],
                      LayoutBuilder(
                        builder: (context, box) {
                          final columns = box.maxWidth >= 1040
                              ? 4
                              : box.maxWidth >= 440
                              ? 2
                              : 1;
                          final width =
                              (box.maxWidth - (columns - 1) * 16) / columns;
                          return Wrap(
                            spacing: 16,
                            runSpacing: 16,
                            children: [
                              SizedBox(
                                width: width,
                                child: _MetricCard(
                                  label: s.totalToday,
                                  value: Money(todayCents).lkrLabel,
                                  detail: s.isSi
                                      ? 'සම්පූර්ණ කළ විකුණුම්'
                                      : 'Completed sales today',
                                  icon: Icons.payments_outlined,
                                  color: AppTheme.berry,
                                  emphasized: true,
                                ),
                              ),
                              SizedBox(
                                width: width,
                                child: _MetricCard(
                                  label: s.billsToday,
                                  value: '$todayBills',
                                  detail: s.isSi
                                      ? 'අද නිකුත් කළ රිසිට්'
                                      : 'Receipts issued today',
                                  icon: Icons.receipt_long_outlined,
                                  color: AppTheme.mint,
                                ),
                              ),
                              SizedBox(
                                width: width,
                                child: _MetricCard(
                                  label: s.pendingSync,
                                  value: '$pendingSync',
                                  detail: s.isSi
                                      ? 'සමමුහුර්තයට බලා සිටී'
                                      : 'Events waiting to sync',
                                  icon: Icons.cloud_upload_outlined,
                                  color: const Color(0xFF6172B5),
                                ),
                              ),
                              SizedBox(
                                width: width,
                                child: _MetricCard(
                                  label: s.lowStock,
                                  value: '${lowStock.length}',
                                  detail: s.isSi
                                      ? 'අවධානය අවශ්‍ය අයිතම'
                                      : 'Items to keep an eye on',
                                  icon: Icons.inventory_2_outlined,
                                  color: const Color(0xFFB47724),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 30),
                      _sectionHeading(
                        s.isSi ? 'සරල පියවර 3ක්' : 'How this shop works',
                        s.isSi
                            ? 'තොගය → විකුණුම් අයිතම → විකුණන්න'
                            : 'Inventory → selling item → sell',
                      ),
                      const SizedBox(height: 16),
                      LayoutBuilder(
                        builder: (context, box) {
                          final columns = box.maxWidth >= 1000
                              ? 3
                              : box.maxWidth >= 550
                              ? 2
                              : 1;
                          final width =
                              (box.maxWidth - (columns - 1) * 14) / columns;
                          final actions = [
                            _ActionCard(
                              icon: Icons.inventory_2_outlined,
                              title: s.isSi
                                  ? '1. තොගය එක් කරන්න'
                                  : '1. Add inventory',
                              detail: s.isSi
                                  ? 'උදා: අයිස්ක්‍රීම් ටැංකි 5L × 5, කෝන්, ටිෂූ'
                                  : 'E.g. 5L ice cream tanks × 5, cones, tissues',
                              color: AppTheme.mint,
                              onTap: () => widget.onNavigate(3),
                            ),
                            _ActionCard(
                              icon: Icons.playlist_add_check_rounded,
                              title: s.isSi
                                  ? '2. විකුණුම් අයිතමය සාදන්න'
                                  : '2. Create selling item',
                              detail: s.isSi
                                  ? 'තොගයෙන් තෝරා එකකට කොපමණද කියන්න'
                                  : 'Pick stock pieces and amount per sale',
                              color: const Color(0xFFC45C26),
                              onTap: widget.onOpenCatalog,
                            ),
                            _ActionCard(
                              icon: Icons.point_of_sale_rounded,
                              title: s.isSi
                                  ? '3. විකුණන්න'
                                  : '3. Sell at the till',
                              detail: s.isSi
                                  ? 'විකුණුමකදී තොගය ස්වයංක්‍රීයව අඩු වේ'
                                  : 'Stock reduces automatically on each sale',
                              color: AppTheme.berry,
                              onTap: () => widget.onNavigate(1),
                            ),
                            _ActionCard(
                              icon: Icons.move_to_inbox_outlined,
                              title: s.openReceive,
                              detail: s.isSi
                                  ? 'නැවත ලැබුණු බඩු තොගයට එක් කරන්න'
                                  : 'Add a delivery to existing stock',
                              color: const Color(0xFF6172B5),
                              onTap: widget.onOpenReceive,
                            ),
                            _ActionCard(
                              icon: Icons.sell_outlined,
                              title: s.openPrices,
                              detail: s.isSi
                                  ? 'විකුණුම් මිල ඉක්මනින් වෙනස් කරන්න'
                                  : 'Quickly change selling prices',
                              color: const Color(0xFF9262A3),
                              onTap: widget.onOpenPrices,
                            ),
                            _ActionCard(
                              icon: Icons.bar_chart_rounded,
                              title: s.openReports,
                              detail: s.isSi
                                  ? 'විකුණුම් සහ ශිෆ්ට් වාර්තා'
                                  : 'Review sales and shifts',
                              color: const Color(0xFF447D94),
                              onTap: () => widget.onNavigate(4),
                            ),
                          ];
                          return Wrap(
                            spacing: 14,
                            runSpacing: 14,
                            children: [
                              for (final action in actions)
                                SizedBox(width: width, child: action),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 30),
                      LayoutBuilder(
                        builder: (context, box) {
                          final stock = _stockPanel(app);
                          final activity = _activityPanel(app);
                          if (box.maxWidth < 850)
                            return Column(
                              children: [
                                stock,
                                const SizedBox(height: 18),
                                activity,
                              ],
                            );
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(flex: 3, child: stock),
                              const SizedBox(width: 18),
                              Expanded(flex: 2, child: activity),
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _stockPanel(AppState app) {
    final s = app.s;
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  s.needsRestock,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => widget.onNavigate(3),
                child: Text(s.isSi ? 'තොගය බලන්න' : 'View stock'),
              ),
            ],
          ),
          Text(
            s.tapToReceive,
            style: const TextStyle(fontSize: 13, color: AppTheme.muted),
          ),
          const SizedBox(height: 10),
          if (lowStock.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 30),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(15),
                    decoration: BoxDecoration(
                      color: AppTheme.mint.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: const Icon(
                      Icons.inventory_2_outlined,
                      color: AppTheme.mint,
                      size: 28,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      s.noLowStock,
                      style: const TextStyle(
                        fontSize: 15,
                        color: AppTheme.muted,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            for (final entry in lowStock)
              InkWell(
                onTap: () => widget.onNavigate(3),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  decoration: const BoxDecoration(
                    border: Border(top: BorderSide(color: AppTheme.border)),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        entry.$2 <= 0
                            ? Icons.warning_amber_rounded
                            : Icons.inventory_2_outlined,
                        size: 20,
                        color: entry.$2 <= 0
                            ? AppTheme.berry
                            : AppTheme.muted,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s.productName(entry.$1.nameSi, entry.$1.nameEn),
                              style: const TextStyle(fontWeight: FontWeight.w600),
                            ),
                            Text(
                              entry.$2 <= 0 ? s.soldOut : s.needsRestock,
                              style: TextStyle(
                                fontSize: 12,
                                color: entry.$2 <= 0
                                    ? AppTheme.berry
                                    : const Color(0xFFB47724),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      _status(
                        '${entry.$2} ${entry.$1.stockUnit}',
                        entry.$2 <= 0
                            ? AppTheme.berry
                            : const Color(0xFFB47724),
                        null,
                      ),
                    ],
                  ),
                ),
              ),
        ],
      ),
    );
  }

  Widget _activityPanel(AppState app) {
    final s = app.s;
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            s.isSi ? 'වෙළඳසැලේ තත්ත්වය' : 'Store status',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 22),
          _statusRow(Icons.cloud_sync_outlined, s.pendingSync, '$pendingSync'),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 14),
            child: Divider(height: 1),
          ),
          _statusRow(Icons.fact_check_outlined, s.variances, '$varianceCount'),
          if (varianceCount > 0) ...[
            const SizedBox(height: 16),
            Text(
              s.investigateHint,
              style: const TextStyle(
                fontSize: 12,
                color: AppTheme.muted,
                height: 1.6,
              ),
            ),
          ],
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _load,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: Text(s.refresh),
            ),
          ),
        ],
      ),
    );
  }

  Widget _statusRow(IconData icon, String title, String value) => Row(
    children: [
      Icon(icon, color: AppTheme.muted, size: 21),
      const SizedBox(width: 12),
      Expanded(child: Text(title, style: const TextStyle(fontSize: 14))),
      const SizedBox(width: 12),
      Text(
        value,
        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
      ),
    ],
  );

  Widget _sectionHeading(String title, String subtitle) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: 5),
      Text(
        subtitle,
        style: const TextStyle(fontSize: 14, color: AppTheme.muted),
      ),
    ],
  );

  Widget _status(String label, Color color, IconData? icon) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(9),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 17, color: color),
          const SizedBox(width: 6),
        ],
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: color,
          ),
        ),
      ],
    ),
  );

  Widget _notice(IconData icon, String text, Color color, {Widget? action}) =>
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Icon(icon, color: color),
            const SizedBox(width: 12),
            Expanded(child: Text(text)),
            if (action != null) action,
          ],
        ),
      );
}

class _Panel extends StatelessWidget {
  final Widget child;
  const _Panel({required this.child});
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(22),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: AppTheme.border),
    ),
    child: child,
  );
}

class _MetricCard extends StatelessWidget {
  final String label;
  final String value;
  final String detail;
  final IconData icon;
  final Color color;
  final bool emphasized;
  const _MetricCard({
    required this.label,
    required this.value,
    required this.detail,
    required this.icon,
    required this.color,
    this.emphasized = false,
  });
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(22),
    decoration: BoxDecoration(
      color: emphasized ? AppTheme.berry : Colors.white,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: emphasized ? AppTheme.berry : AppTheme.border),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: emphasized
                      ? Colors.white.withValues(alpha: 0.85)
                      : AppTheme.muted,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                color: emphasized
                    ? Colors.white.withValues(alpha: 0.14)
                    : color.withValues(alpha: 0.07),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(
                icon,
                color: emphasized ? Colors.white : color,
                size: 21,
              ),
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
              fontSize: 30,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.8,
              color: emphasized ? Colors.white : AppTheme.ink,
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          detail,
          style: TextStyle(
            fontSize: 12,
            height: 1.5,
            color: emphasized
                ? Colors.white.withValues(alpha: 0.78)
                : AppTheme.muted,
          ),
        ),
      ],
    ),
  );
}

class _ActionCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String detail;
  final Color color;
  final VoidCallback onTap;
  const _ActionCard({
    required this.icon,
    required this.title,
    required this.detail,
    required this.color,
    required this.onTap,
  });
  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: const BorderSide(color: AppTheme.border),
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(icon, color: color, size: 24),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    detail,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.muted,
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
