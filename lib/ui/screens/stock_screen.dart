import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_state.dart';
import '../../data/db/app_database.dart';
import '../../l10n/app_strings.dart';
import '../../services/auth_service.dart';
import '../theme/app_theme.dart';
import '../widgets/pack_quantity_fields.dart';
import '../widgets/receive_stock_dialog.dart';
import '../widgets/stock_picker.dart';
import '../widgets/workspace_widgets.dart';
import 'inventory/item_editor.dart';
import 'receive_screen.dart';

class StockScreen extends StatefulWidget {
  const StockScreen({
    super.key,
    this.onAddItem,
    this.onEditItem,
    this.onOpenReceive,
  });
  final Future<void> Function()? onAddItem;
  final Future<void> Function(Product)? onEditItem;
  final Future<void> Function()? onOpenReceive;

  @override
  State<StockScreen> createState() => _StockScreenState();
}

enum _Filter { active, low, empty, inactive }

class _StockRow {
  const _StockRow(this.product, this.onHand, this.available);
  final Product product;
  final int onHand;
  final int available;

  int get priority => available <= 0
      ? 0
      : available <= product.reorderLevel
      ? 1
      : 2;

  bool matches(_Filter filter) {
    if (filter == _Filter.inactive) return !product.isActive;
    if (!product.isActive) return false;
    return switch (filter) {
      _Filter.low => priority == 1,
      _Filter.empty => priority == 0,
      _ => true,
    };
  }
}

class _StockScreenState extends State<StockScreen> {
  List<_StockRow> _rows = [];
  final _search = TextEditingController();
  _Filter _filter = _Filter.active;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    final items = (await app.inventory.listStockItems(activeOnly: false))
        .where((p) => p.shopId == app.session?.shop.id)
        .toList();
    final balances = await app.db.select(app.db.stockBalances).get();
    final onHand = {for (final b in balances) b.productId: b.quantity};
    final available = await app.inventory.availableQuantities(
      items.map((p) => p.id),
    );
    final rows =
        [
          for (final p in items)
            _StockRow(p, onHand[p.id] ?? 0, available[p.id] ?? 0),
        ]..sort((a, b) {
          final priority = a.priority.compareTo(b.priority);
          if (priority != 0) return priority;
          return a.product.nameEn.toLowerCase().compareTo(
            b.product.nameEn.toLowerCase(),
          );
        });
    if (!mounted) return;
    setState(() {
      _loading = false;
      _rows = rows;
      if (_filter == _Filter.inactive &&
          rows.every((r) => r.product.isActive)) {
        _filter = _Filter.active;
      }
    });
  }

  Future<void> _after(
    Future<void> Function() action, {
    bool reset = false,
  }) async {
    await action();
    if (!mounted) return;
    if (reset) {
      _filter = _Filter.active;
      _search.clear();
    }
    await _load();
  }

  Future<void> _addStockItem() async {
    if (widget.onAddItem != null) {
      await _after(widget.onAddItem!, reset: true);
      return;
    }
    await _after(() async {
      await editItem(context, stock: true);
    }, reset: true);
  }

  Future<void> _editStockItem(Product product) async {
    if (widget.onEditItem != null) {
      await _after(() => widget.onEditItem!(product));
      return;
    }
    await _after(() async {
      await editItem(context, existing: product);
    });
  }

  Future<void> _openDelivery() async {
    if (widget.onOpenReceive != null) {
      await _after(widget.onOpenReceive!);
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const ReceiveScreen()),
    );
    if (mounted) await _load();
  }

  Future<void> _restock(Product product) async {
    if (await receiveStock(context, product) && mounted) await _load();
  }

  Future<void> _preparedWaste() async {
    final app = context.read<AppState>();
    final s = app.s;
    final products = await app.inventory.listSellables();
    if (!mounted) return;
    final product = await pickInventoryEntry<Product>(
      context,
      title: s.sellableItems,
      entries: products
          .where((p) => p.shopId == app.session?.shop.id && p.trackStock)
          .toList(),
      productOf: (item) => item,
    );
    if (!mounted || product == null) return;
    String? flavourId;
    if (await app.inventory.usesLegacyScoops(product)) {
      if (!mounted) return;
      final flavour = await pickInventoryEntry<Product>(
        context,
        title: s.pickFlavour,
        entries: [
          for (final row in _rows)
            if (row.product.isActive &&
                !row.product.isSellable &&
                row.product.baseUnit == 'g' &&
                row.product.category == 'ice_cream')
              row.product,
        ],
        productOf: (item) => item,
      );
      if (flavour == null) return;
      flavourId = flavour.id;
    }
    if (mounted) await _record(product, prepared: true, flavourId: flavourId);
  }

  /// A physical count is an audit entry. Waste deducts stock immediately.
  Future<void> _record(
    Product product, {
    int? count,
    bool prepared = false,
    String? flavourId,
  }) async {
    final app = context.read<AppState>();
    final s = app.s;
    final si = s.isSi;
    final shiftId = app.openShift?.id;
    if (count == null && shiftId == null) {
      app.flashError(s.shiftRequired);
      return;
    }
    final name = s.productName(product.nameSi, product.nameEn);
    final unit = prepared
        ? (si ? 'කොටස්' : 'servings')
        : s.unitWord(product.baseUnit);
    var amount = count ?? 1;
    var reason = 'extra_usage';
    final reasons = {
      'extra_usage': s.reasonExtraUsage,
      'dropped': s.reasonDropped,
      'damaged': s.reasonDamaged,
      if (!prepared) 'expired': s.reasonExpired,
      'internal': s.reasonInternal,
    };
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) {
          final valid = amount >= (count == null ? 1 : 0);
          return AlertDialog(
            scrollable: true,
            insetPadding: const EdgeInsets.all(12),
            title: Text(
              count == null ? s.wasteTitle(name) : s.countTitle(name),
            ),
            content: SizedBox(
              width: 390,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (count != null)
                    Text(
                      si
                          ? 'මෙය ගණන් කිරීමක් පමණි. තොගය වෙනස් නොවේ.'
                          : 'This records a count. Your stock stays the same.',
                    )
                  else if (prepared)
                    Text(
                      si
                          ? 'එක් කොටසකට අවශ්‍ය සියලු ද්‍රව්‍ය තොගයෙන් අඩු වේ.'
                          : 'This deducts the ingredients for each serving.',
                    ),
                  const SizedBox(height: 14),
                  TextFormField(
                    initialValue: '${count ?? 1}',
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: count == null
                          ? s.qtyLabel(unit)
                          : s.measuredLabel(unit),
                      errorText: valid
                          ? null
                          : (si
                                ? 'නිවැරදි ප්‍රමාණයක් ඇතුළත් කරන්න'
                                : 'Enter a whole quantity'),
                    ),
                    onChanged: (value) => update(() {
                      amount = value.trim() == '0'
                          ? 0
                          : parseStockAmount(value, 'piece') ?? -1;
                    }),
                  ),
                  if (count == null) ...[
                    const SizedBox(height: 14),
                    DropdownButtonFormField<String>(
                      initialValue: reason,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: si ? 'හේතුව' : 'Reason',
                      ),
                      items: [
                        for (final e in reasons.entries)
                          DropdownMenuItem(value: e.key, child: Text(e.value)),
                      ],
                      onChanged: (value) =>
                          update(() => reason = value ?? reason),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(s.cancel),
              ),
              FilledButton(
                onPressed: valid ? () => Navigator.pop(ctx, true) : null,
                child: Text(
                  count == null
                      ? (si ? 'තොගයෙන් අඩු කරන්න' : 'Deduct stock')
                      : s.save,
                ),
              ),
            ],
          );
        },
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      if (count != null) {
        final saved = await app.stock.recordCount(
          session: app.session!,
          productId: product.id,
          measuredQty: amount,
          shiftId: shiftId,
        );
        app.flashOk(
          s.countResult(
            saved.expectedQty,
            saved.measuredQty,
            saved.varianceQty,
            unit,
          ),
        );
      } else {
        if (prepared) {
          await app.stock.recordRecipeUsage(
            session: app.session!,
            sellableProductId: product.id,
            servings: amount,
            shiftId: shiftId!,
            reason: reason,
            flavourProductId: flavourId,
          );
        } else {
          await app.stock.recordWaste(
            session: app.session!,
            productId: product.id,
            qty: amount,
            shiftId: shiftId!,
            reason: reason,
            note: reasons[reason],
          );
        }
        app.flashOk(s.wasteOk(amount, unit));
      }
      if (mounted) await _load();
    } catch (e) {
      app.flashError(e is AuthException && si ? e.messageSi : e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final owner = app.session?.isOwner == true;
    final s = app.s;
    final si = s.isSi;
    final query = _search.text.trim().toLowerCase();
    final visible = _rows.where((row) {
      final p = row.product;
      return row.matches(_filter) &&
          '${p.nameSi} ${p.nameEn} ${p.sku}'.toLowerCase().contains(query);
    }).toList();
    final labels = {
      _Filter.active: si ? 'සියල්ල' : 'All',
      _Filter.low: s.lowStock,
      _Filter.empty: si ? 'තොග අවසන්' : 'Out of stock',
      if (_rows.any((r) => !r.product.isActive)) _Filter.inactive: s.inactive,
    };
    final header = WorkspaceHeading(
      title: s.inventoryDashboard,
      subtitle: si
          ? 'මෙහි අයිස්ක්‍රීම් ටැංකි, කෝන්, ටිෂූ වැනි තොගය එක් කරන්න. පසුව Manage items වෙතින් විකුණුම් අයිතම සාදන්න.'
          : 'Add tanks, cones, tissues and other stock here. Then create selling items under Manage items.',
      action: owner
          ? FilledButton.icon(
              onPressed: _addStockItem,
              icon: const Icon(Icons.add_rounded),
              label: Text(s.newStockItem),
            )
          : null,
    );
    final search = TextField(
      controller: _search,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        prefixIcon: const Icon(Icons.search_rounded),
        hintText: s.searchStock,
        suffixIcon: query.isEmpty
            ? null
            : IconButton(
                onPressed: () => setState(_search.clear),
                tooltip: s.clearCart,
                icon: const Icon(Icons.close),
              ),
      ),
    );
    final tools = PopupMenuButton<String>(
      tooltip: si ? 'තවත්' : 'More actions',
      onSelected: (action) {
        if (action == 'refresh') _load();
        if (action == 'delivery') _openDelivery();
        if (action == 'waste') _preparedWaste();
      },
      itemBuilder: (_) => [
        if (owner)
          PopupMenuItem(value: 'delivery', child: Text(s.receive)),
        if (owner)
          PopupMenuItem(
            value: 'waste',
            child: Text(
              si ? 'සකස් කළ භාණ්ඩ අපතේ යාම' : 'Record prepared item waste',
            ),
          ),
        PopupMenuItem(value: 'refresh', child: Text(s.refresh)),
      ],
    );
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.all(
          MediaQuery.sizeOf(context).width < 600 ? 14 : 24,
        ),
        itemCount: visible.isEmpty ? 2 : visible.length + 1,
        itemBuilder: (context, index) {
          if (index == 0) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                header,
                if (app.lastError?.isNotEmpty == true)
                  WorkspaceNotice(message: app.lastError!, error: true),
                if (app.lastSuccess?.isNotEmpty == true)
                  WorkspaceNotice(message: app.lastSuccess!),
                Row(
                  children: [
                    Expanded(child: search),
                    const SizedBox(width: 8),
                    if (owner)
                      IconButton.outlined(
                        tooltip: s.receive,
                        onPressed: _openDelivery,
                        icon: const Icon(Icons.local_shipping_outlined),
                      ),
                    tools,
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final entry in labels.entries)
                      Builder(
                        builder: (_) {
                          final selected = _filter == entry.key;
                          final count = _rows
                              .where((r) => r.matches(entry.key))
                              .length;
                          return FilterChip(
                            selected: selected,
                            showCheckmark: false,
                            label: Text('${entry.value} ($count)'),
                            labelStyle: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 14,
                              color: selected ? Colors.white : AppTheme.ink,
                            ),
                            selectedColor: AppTheme.berry,
                            backgroundColor: Colors.white,
                            surfaceTintColor: Colors.transparent,
                            side: BorderSide(
                              color: selected
                                  ? AppTheme.berry
                                  : const Color(0xFFB8BCC8),
                              width: 1.5,
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 11,
                            ),
                            onSelected: (_) =>
                                setState(() => _filter = entry.key),
                          );
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 16),
              ],
            );
          }
          if (visible.isEmpty) {
            return Padding(
              padding: const EdgeInsets.all(32),
              child: Center(
                child: _loading
                    ? const CircularProgressIndicator()
                    : Text(
                        _rows.isEmpty
                            ? s.noItemsYet
                            : si
                            ? 'භාණ්ඩ හමු නොවීය'
                            : 'No matching items',
                      ),
              ),
            );
          }
          return _stockRow(s, visible[index - 1], owner);
        },
      ),
    );
  }

  Widget _stockRow(AppStrings s, _StockRow row, bool owner) {
    final p = row.product;
    final si = s.isSi;
    final active = p.isActive;
    final color = !active
        ? AppTheme.muted
        : switch (row.priority) {
            0 => AppTheme.berry,
            1 => const Color(0xFF996114),
            _ => AppTheme.mint,
          };
    final status = !active
        ? s.inactive
        : switch (row.priority) {
            0 => si ? 'තොග අවසන්' : 'Out of stock',
            1 => s.lowStock,
            _ => si ? 'තොග ඇත' : 'In stock',
          };
    final details = Row(
      children: [
        StockIcon(p),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                s.productName(p.nameSi, p.nameEn),
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                status,
                style: TextStyle(color: color, fontWeight: FontWeight.w600),
              ),
              if (row.onHand > row.available)
                Text(
                  '${s.expired} · ${stockQuantityLabel(row.onHand - row.available, p.baseUnit, si)}',
                  style: const TextStyle(color: AppTheme.berry),
                ),
            ],
          ),
        ),
      ],
    );
    final qty = Text(
      stockQuantityLabel(row.available, p.baseUnit, si),
      style: TextStyle(fontWeight: FontWeight.bold, color: color, fontSize: 16),
    );
    final actions = Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (active)
          OutlinedButton.icon(
            onPressed: () => _restock(p),
            icon: const Icon(Icons.add, size: 18),
            label: Text(s.addStock),
          )
        else
          OutlinedButton.icon(
            onPressed: () => _editStockItem(p),
            icon: const Icon(Icons.edit_outlined, size: 18),
            label: Text(s.editItem),
          ),
        if (active)
          PopupMenuButton<String>(
            tooltip: si ? 'තවත්' : 'More',
            onSelected: (action) {
              if (action == 'edit') _editStockItem(p);
              if (action == 'count') _record(p, count: row.onHand);
              if (action == 'waste') _record(p);
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'edit', child: Text(s.editItem)),
              PopupMenuItem(value: 'count', child: Text(s.countStock)),
              PopupMenuItem(
                value: 'waste',
                child: Text(si ? 'අපතේ යාම' : 'Record waste'),
              ),
            ],
          ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: LayoutBuilder(
            builder: (_, constraints) {
              final narrow = constraints.maxWidth < 630;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(child: details),
                      const SizedBox(width: 12),
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: constraints.maxWidth * .35,
                        ),
                        child: qty,
                      ),
                      if (owner && !narrow) ...[
                        const SizedBox(width: 20),
                        actions,
                      ],
                    ],
                  ),
                  if (owner && narrow) ...[
                    const SizedBox(height: 10),
                    Align(alignment: Alignment.centerRight, child: actions),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
