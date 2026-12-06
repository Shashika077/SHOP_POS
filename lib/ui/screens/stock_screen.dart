import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_state.dart';
import '../../core/stock_math.dart';
import '../../data/db/app_database.dart';
import '../theme/app_theme.dart';
import '../widgets/workspace_widgets.dart';

class StockScreen extends StatefulWidget {
  const StockScreen({super.key});

  @override
  State<StockScreen> createState() => _StockScreenState();
}

class _StockScreenState extends State<StockScreen> {
  List<(Product, int)> rows = [];
  String query = '';
  bool loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final db = context.read<AppState>().db;
    final products = await db.select(db.products).get();
    final bals = await db.select(db.stockBalances).get();
    final map = {for (final b in bals) b.productId: b.quantity};
    if (!mounted) return;
    final list = products
        .where(
          (p) =>
              p.category != 'ice_cream' ||
              p.stockUnit == 'g' ||
              !p.isSellable,
        )
        .map((p) => (p, map[p.id] ?? 0))
        .toList();
    list.sort((a, b) {
      final pa = StockMath.restockPriority(a.$2, a.$1.stockUnit);
      final pb = StockMath.restockPriority(b.$2, b.$1.stockUnit);
      if (pa != pb) return pa.compareTo(pb);
      return a.$1.nameEn.compareTo(b.$1.nameEn);
    });
    setState(() {
      loading = false;
      rows = list;
    });
  }

  Future<void> _receiveDelivery(Product p) async {
    final app = context.read<AppState>();
    final s = app.s;
    if (app.session?.isOwner != true) return;
    final packs = await (app.db.select(app.db.packs)
          ..where((row) => row.productId.equals(p.id)))
        .get();
    if (packs.isEmpty) {
      app.flashError(s.isSi ? 'පැකට් නැත' : 'No pack set for this item');
      return;
    }
    final pack = packs.first;
    final qtyCtrl = TextEditingController(text: '1');
    final packsEntered = await showDialog<int>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setLocal) {
            final n = int.tryParse(qtyCtrl.text.trim()) ?? 0;
            final incoming = n > 0
                ? StockMath.packsToBase(n, pack.unitsPerPack)
                : 0;
            final unit = s.unitWord(p.stockUnit);
            return AlertDialog(
              title: Text(s.productName(p.nameSi, p.nameEn)),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(s.tapToReceive, style: const TextStyle(color: AppTheme.muted)),
                  const SizedBox(height: 12),
                  TextField(
                    controller: qtyCtrl,
                    autofocus: true,
                    keyboardType: TextInputType.number,
                    onChanged: (_) => setLocal(() {}),
                    decoration: InputDecoration(labelText: s.packQty),
                  ),
                  const SizedBox(height: 14),
                  if (n > 0)
                    Text(
                      s.receivePlainWords(
                        packs: n,
                        unitsPerPack: pack.unitsPerPack,
                        incoming: incoming,
                        unitWord: unit,
                      ),
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                        height: 1.4,
                      ),
                    ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(s.cancel),
                ),
                FilledButton(
                  onPressed: n > 0 ? () => Navigator.pop(ctx, n) : null,
                  child: Text(s.confirmReceive),
                ),
              ],
            );
          },
        );
      },
    );
    if (packsEntered == null) return;
    try {
      final line = await app.stock.previewReceive(
        pack: pack,
        packsEntered: packsEntered,
      );
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(s.confirmReceive),
          content: Text(
            s.receivePreview(
              packs: line.packsEntered,
              unitsPerPack: line.pack.unitsPerPack,
              oldBal: line.oldBalance,
              incoming: line.baseQty,
              newBal: line.newBalance,
              unitWord: s.unitWord(p.stockUnit),
            ),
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
      await app.stock.confirmReceive(session: app.session!, lines: [line]);
      app.flashOk(s.stockAdded(line.baseQty, p.stockUnit));
      await _load();
    } catch (e) {
      app.flashError(e.toString());
    }
  }

  Future<void> _count(Product p, int expected) async {
    final app = context.read<AppState>();
    final s = app.s;
    final ctrl = TextEditingController(text: '$expected');
    final measured = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.countTitle(s.productName(p.nameSi, p.nameEn))),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: s.measuredLabel(p.stockUnit)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, int.tryParse(ctrl.text.trim())),
            child: Text(s.save),
          ),
        ],
      ),
    );
    if (measured == null) return;
    try {
      final c = await app.stock.recordCount(
        session: app.session!,
        productId: p.id,
        measuredQty: measured,
        shiftId: app.openShift?.id,
      );
      app.flashOk(
        s.countResult(c.expectedQty, c.measuredQty, c.varianceQty, p.stockUnit),
      );
      await _load();
    } catch (e) {
      app.flashError(e.toString());
    }
  }

  Future<void> _addStock(Product p) async {
    final app = context.read<AppState>();
    final s = app.s;
    final ctrl = TextEditingController();
    final qty = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${s.addStock}\n${s.productName(p.nameSi, p.nameEn)}'),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: s.qtyLabel(p.stockUnit)),
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, int.tryParse(ctrl.text.trim())),
            child: Text(s.save),
          ),
        ],
      ),
    );
    if (qty == null) return;
    try {
      await app.catalog.addStock(
        session: app.session!,
        productId: p.id,
        qty: qty,
      );
      app.flashOk(s.stockAdded(qty, p.stockUnit));
      await _load();
    } catch (e) {
      app.flashError(e.toString());
    }
  }

  Future<void> _waste(Product p) async {
    final app = context.read<AppState>();
    final s = app.s;
    if (app.openShift == null) {
      app.flashError(s.shiftRequired);
      return;
    }
    final ctrl = TextEditingController(text: '1');
    var reason = 'extra_usage';
    final reasons = {
      'extra_usage': s.isSi ? 'අමතර භාවිතය' : 'Extra usage',
      'dropped': s.isSi ? 'වැටුණා' : 'Dropped',
      'damaged': s.isSi ? 'හානි' : 'Damaged',
      'expired': s.isSi ? 'කල් ඉකුත්' : 'Expired',
      'internal': s.isSi ? 'අභ්‍යන්තර' : 'Internal / prepared waste',
    };
    final result = await showDialog<(int, String)>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(s.wasteTitle(s.productName(p.nameSi, p.nameEn))),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: ctrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: s.qtyLabel(p.baseUnit.isNotEmpty ? p.baseUnit : p.stockUnit),
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                // ignore: deprecated_member_use
                value: reason,
                decoration: InputDecoration(
                  labelText: s.isSi ? 'හේතුව' : 'Reason',
                ),
                items: [
                  for (final e in reasons.entries)
                    DropdownMenuItem(value: e.key, child: Text(e.value)),
                ],
                onChanged: (v) => setLocal(() => reason = v ?? reason),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(s.cancel),
            ),
            FilledButton(
              onPressed: () {
                final q = int.tryParse(ctrl.text.trim());
                if (q == null) return;
                Navigator.pop(ctx, (q, reason));
              },
              child: Text(s.save),
            ),
          ],
        ),
      ),
    );
    if (result == null) return;
    try {
      final recipe = await app.inventory.resolveRecipe(
        product: p,
        allowEmpty: true,
      );
      if (p.isSellable && recipe.isNotEmpty) {
        await app.stock.recordRecipeUsage(
          session: app.session!,
          sellableProductId: p.id,
          servings: result.$1,
          shiftId: app.openShift!.id,
          reason: result.$2,
        );
      } else {
        await app.stock.recordWaste(
          session: app.session!,
          productId: p.id,
          qty: result.$1,
          shiftId: app.openShift!.id,
          reason: result.$2,
          note: reasons[result.$2],
        );
      }
      app.flashOk(s.wasteOk(result.$1, p.baseUnit.isNotEmpty ? p.baseUnit : p.stockUnit));
      await _load();
    } catch (e) {
      app.flashError(e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final s = app.s;
    final visible = rows
        .where(
          (row) => '${row.$1.nameSi} ${row.$1.nameEn} ${row.$1.sku}'
              .toLowerCase()
              .contains(query.toLowerCase()),
        )
        .toList();
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(24),
        children: [
          WorkspaceHeading(
            title: s.stock,
            subtitle: s.isSi
                ? 'තොග මට්ටම් සහ ගණන් කිරීම් එකම තැනක.'
                : 'A clear view of everything on your shelves.',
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
          TextField(
            onChanged: (value) => setState(() => query = value),
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search_rounded),
              hintText: s.isSi ? 'භාණ්ඩ සොයන්න...' : 'Search inventory...',
            ),
          ),
          const SizedBox(height: 20),
          if (loading)
            const Center(child: CircularProgressIndicator())
          else if (visible.isEmpty)
            Padding(
              padding: const EdgeInsets.all(40),
              child: Center(
                child: Text(s.isSi ? 'භාණ්ඩ හමු නොවීය' : 'No matching items'),
              ),
            )
          else
            Card(
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (var i = 0; i < visible.length; i++) ...[
                    if (i > 0) const Divider(),
                    _stockRow(app, visible[i].$1, visible[i].$2),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _stockRow(AppState app, Product p, int qty) {
    final s = app.s;
    final priority = StockMath.restockPriority(qty, p.stockUnit);
    final statusColor = priority == 0
        ? AppTheme.berry
        : priority == 1
        ? const Color(0xFFB47724)
        : AppTheme.mint;
    final statusLabel = priority == 0
        ? s.soldOut
        : priority == 1
        ? s.needsRestock
        : null;
    return InkWell(
      onTap: app.session?.isOwner == true ? () => _receiveDelivery(p) : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final details = Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: AppTheme.background,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.inventory_2_outlined,
                    size: 21,
                    color: AppTheme.muted,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.productName(p.nameSi, p.nameEn),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        statusLabel ?? (s.isSi ? p.nameEn : p.nameSi),
                        style: TextStyle(
                          fontSize: 12,
                          color: statusLabel != null
                              ? statusColor
                              : AppTheme.muted,
                          fontWeight: statusLabel != null
                              ? FontWeight.w700
                              : FontWeight.w400,
                        ),
                      ),
                      if (app.session?.isOwner == true) ...[
                        const SizedBox(height: 4),
                        Text(
                          s.tapToReceive,
                          style: const TextStyle(
                            fontSize: 11,
                            color: AppTheme.muted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            );
            final actions = Wrap(
              spacing: 4,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.end,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.07),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Text(
                    '$qty ${p.stockUnit}',
                    style: TextStyle(
                      color: statusColor,
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                    ),
                  ),
                ),
                if (app.session?.isOwner == true) ...[
                  IconButton(
                    icon: const Icon(Icons.local_shipping_outlined, size: 21),
                    tooltip: s.receive,
                    onPressed: () => _receiveDelivery(p),
                  ),
                  IconButton(
                    icon: const Icon(Icons.add_box_outlined, size: 21),
                    tooltip: s.addStock,
                    onPressed: () => _addStock(p),
                  ),
                  IconButton(
                    icon: const Icon(Icons.scale_outlined, size: 21),
                    tooltip: s.countStock,
                    onPressed: () => _count(p, qty),
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline_rounded, size: 21),
                    tooltip: s.isSi ? 'අපතේ' : 'Waste',
                    onPressed: () => _waste(p),
                  ),
                ],
              ],
            );
            if (constraints.maxWidth < 550) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  details,
                  const SizedBox(height: 12),
                  Align(alignment: Alignment.centerRight, child: actions),
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: details),
                const SizedBox(width: 20),
                actions,
              ],
            );
          },
        ),
      ),
    );
  }
}
