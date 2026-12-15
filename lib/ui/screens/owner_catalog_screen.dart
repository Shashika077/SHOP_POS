import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_state.dart';
import '../../core/money.dart';
import '../../data/db/app_database.dart';
import '../../l10n/app_strings.dart';
import '../../services/inventory_service.dart';
import '../theme/app_theme.dart';
import '../widgets/pack_quantity_fields.dart';
import '../widgets/stock_picker.dart';
import '../widgets/workspace_widgets.dart';
import 'inventory/item_editor.dart';

/// Owners and cashiers manage what appears at the till. Physical inventory
/// lives in Stock, with a shortcut to create missing ingredients in the picker.
class OwnerCatalogScreen extends StatefulWidget {
  const OwnerCatalogScreen({super.key});

  @override
  State<OwnerCatalogScreen> createState() => _OwnerCatalogScreenState();
}

class _Entry {
  final Product product;
  final Pack? pack;
  final SellableAvailability availability;
  final bool chooseFlavour;
  final List<(Product, int)> ingredients;

  const _Entry(this.product, this.pack, this.availability, this.chooseFlavour, this.ingredients);

  bool matches(String query) {
    bool has(Product p) => '${p.nameEn} ${p.nameSi} ${p.sku}'.toLowerCase().contains(query);
    return has(product) || (pack?.barcode ?? '').toLowerCase().contains(query) ||
      ingredients.any((pair) => has(pair.$1));
  }

  String summary(AppStrings s) {
    if (chooseFlavour) return s.chooseAtSale;
    return [
      for (final (item, qty) in ingredients)
        '${s.productName(item.nameSi, item.nameEn)} × ${item.baseUnit == 'piece' ? qty : stockQuantityLabel(qty, item.baseUnit, s.isSi)}',
    ].join('   ·   ');
  }

  (String, Color) status(AppStrings s) {
    if (!product.isActive) return (s.inactive, AppTheme.muted);
    if (pack == null || pack!.sellingPriceCents <= 0) return (s.noPrice, AppTheme.berry);
    if (chooseFlavour) return (s.chooseAtSale, AppTheme.mint);
    if (availability.status == SellableAvailabilityStatus.missingIngredient) {
      return (s.needsRecipe, AppTheme.berry);
    }
    if (!availability.canSell) return (s.soldOut, const Color(0xff9c5004));
    final count = availability.maxQuantity;
    return (count == null ? s.itemActive : s.canMake(count), AppTheme.mint);
  }
}

class _OwnerCatalogScreenState extends State<OwnerCatalogScreen> {
  List<_Entry>? rows;
  bool failed = false;
  final search = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    try {
      final products = await app.inventory.listSellables(activeOnly: false);
      final stock = await app.inventory.listStockItems(activeOnly: false);
      final items = {for (final p in stock) p.id: p};
      final packs = await app.db.select(app.db.packs).get();
      final byId = {for (final p in packs) if (p.isDefaultSell && p.isActive) p.productId: p};
      final entries = <_Entry>[];
      for (final p in products) {
        if (!mounted) return;
        final legacy = await app.inventory.usesLegacyScoops(p);
        final status = await app.inventory.sellableStatus(product: p);
        entries.add(_Entry(p, byId[p.id], status, legacy, [
          for (final line in status.requiredByItem.entries)
            if (items[line.key] != null) (items[line.key]!, line.value),
        ]));
      }
      if (!mounted) return;
      setState(() { rows = entries; failed = false; });
    } catch (e, stack) {
      debugPrint('Loading selling items failed: $e\n$stack');
      if (mounted) setState(() => failed = true);
    }
  }

  Future<void> _edit({Product? item, bool variant = false}) async {
    final id = await editItem(context, existing: item, variant: variant);
    if (!mounted) return;
    if (id != null && item == null) search.clear();
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>().s;
    final query = search.text.toLowerCase().trim();
    final visible = rows?.where((r) => r.matches(query)).toList() ?? [];
    final narrow = MediaQuery.sizeOf(context).width < 600;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1260),
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.all(narrow ? 14 : 26),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            itemCount: visible.isEmpty ? 2 : visible.length + 1,
            itemBuilder: (_, i) {
              if (i == 0) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                WorkspaceHeading(
                  title: s.sellableProducts,
                  subtitle: s.isSi
                      ? 'මිල දෙන්න, පසුව තොගයෙන් අයිස්ක්‍රීම් / කෝන් / ටිෂූ වැනි දේ තෝරා එකකට කොපමණද කියන්න.'
                      : 'Set the price, then pick inventory (ice cream, cone, tissue…) and how much each sale uses.',
                  action: FilledButton.icon(
                    key: const ValueKey('new-selling-item'),
                    onPressed: _edit,
                    icon: const Icon(Icons.add_rounded),
                    label: Text(s.newSellingItem),
                  ),
                ),
                TextField(
                  key: const ValueKey('search-selling-items'),
                  controller: search, onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    hintText: s.isSi ? 'භාණ්ඩ හෝ අමුද්‍රව්‍ය සොයන්න' : 'Search items or ingredients',
                    suffixIcon: query.isEmpty ? null : IconButton(
                      tooltip: s.clearCart, icon: const Icon(Icons.close),
                      onPressed: () => setState(search.clear),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                if (failed) TextButton.icon(
                  onPressed: _load, icon: const Icon(Icons.refresh), label: Text(s.tryAgain),
                ),
              ]);
              if (visible.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 32),
                  child: rows == null
                    ? (failed ? const SizedBox() : const Center(child: CircularProgressIndicator()))
                    : Text(query.isEmpty ? s.noItemsYet : (s.isSi ? 'භාණ්ඩ හමු නොවීය' : 'No matching items'),
                        textAlign: TextAlign.center),
                );
              }
              return _row(visible[i-1], s);
            },
          ),
        ),
      ),
    );
  }

  Widget _row(_Entry row, AppStrings s) {
    final p = row.product;
    final (label, color) = row.status(s);
    final description = row.summary(s);
    final price = row.pack == null ? s.noPrice : Money(row.pack!.sellingPriceCents).lkrLabel;
    final badge = Container(
      decoration: BoxDecoration(color: color.withValues(alpha: .08), borderRadius: BorderRadius.circular(9)),
      padding: const EdgeInsets.symmetric(horizontal: 10,vertical: 6),
      child: Text(label, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13,color: color)),
    );
    final amount = Text(price,style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700));
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _edit(item: p),
          child: LayoutBuilder(builder: (_, box) {
            final wide = box.maxWidth >= 720;
            return Padding(
              padding: EdgeInsets.fromLTRB(wide ? 20 : 14, 16, 8, 16),
              child: Row(
                crossAxisAlignment: wide ? CrossAxisAlignment.center : CrossAxisAlignment.start,
                children: [
                  StockIcon(p),
                  SizedBox(width: wide ? 18 : 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(s.productName(p.nameSi, p.nameEn),
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                      if (description.isNotEmpty && !row.chooseFlavour) ...[
                        const SizedBox(height: 4),
                        Text(description, maxLines: 2, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13, color: AppTheme.muted)),
                      ],
                      if (!wide) ...[
                        const SizedBox(height: 8),
                        Wrap(spacing: 12, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [amount,badge]),
                      ],
                    ]),
                  ),
                  if (wide) ...[
                    const SizedBox(width: 10),
                    ConstrainedBox(constraints: const BoxConstraints(maxWidth: 172), child: badge),
                    const SizedBox(width: 18),
                    SizedBox(width: 130, child: Align(alignment: Alignment.centerRight,child: amount)),
                    const SizedBox(width: 12),
                    IconButton(
                      tooltip: s.editItem, onPressed: () => _edit(item: p),
                      icon: const Icon(Icons.edit_outlined, size:20),
                    ),
                  ],
                  PopupMenuButton<String>(
                    onSelected: (choice) => _edit(item: p, variant: choice == 'variant'),
                    itemBuilder: (_) => [
                      PopupMenuItem(value: 'edit', child: Text(s.editItem)),
                      if (p.isActive && !row.chooseFlavour)
                        PopupMenuItem(value: 'variant', child: Text(s.isSi ? 'විකල්පයක් එකතු කරන්න' : 'Add a variant')),
                    ],
                  ),
                ],
              ),
            );
          }),
        ),
      ),
    );
  }
}
