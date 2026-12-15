import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../app_state.dart';
import '../../../data/db/app_database.dart';
import '../../../l10n/app_strings.dart';
import '../../../services/inventory_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/pack_quantity_fields.dart';
import '../../widgets/stock_picker.dart';

/// Draft values stay attached to stock IDs when the picker is reopened.
class RecipeDraft {
  final Map<String, String> amounts = {};
  /// Display unit for [amounts] (`ml`/`L`, `g`/`kg`, or `piece`).
  final Map<String, String> amountUnits = {};
  final Map<String, String> missing = {};
  final Map<String, String?> _notes = {};
  Map<String, Product> stock = {};
  Map<String, int> available = {};
  bool chooseFlavour = false;
  Product? _existing;

  Future<void> loadStock(AppState app) async {
    final items = await app.inventory.listStockItems(activeOnly: false);
    stock = {for (final p in items) if (p.isActive || p.id == _existing?.id) p.id: p};
    available = await app.inventory.availableQuantities(stock.keys);
  }

  Future<void> load(AppState app, Product? existing) async {
    _existing = existing;
    await loadStock(app);
    if (existing == null) return;
    chooseFlavour = await app.inventory.usesLegacyScoops(existing);
    final lines = await app.inventory.resolveRecipe(product: existing, allowEmpty: true);
    for (final line in lines) {
      final id = line.stockItemId;
      if (id == null || !stock.containsKey(id)) {
        final p = id == null ? null : await (app.db.select(app.db.products)
            ..where((row) => row.id.equals(id))).getSingleOrNull();
        final name = p != null ? app.s.productName(p.nameSi,p.nameEn) : line.placeholderName;
        missing['${missing.length}'] =
            '${name ?? app.s.stockItems} · ${line.qtyInBaseUnit} ${p?.baseUnit ?? line.placeholderUnit ?? ''}';
      } else {
        amountUnits.putIfAbsent(id, () => stock[id]!.baseUnit);
        final qty = (quantity(id) ?? 0) + line.qtyInBaseUnit;
        amounts[id] = '$qty';
        amountUnits[id] = stock[id]!.baseUnit;
        _notes[id] = line.note;
      }
    }
  }

  void select(Iterable<String> ids) {
    amounts.removeWhere((id, _) => !ids.contains(id));
    amountUnits.removeWhere((id, _) => !ids.contains(id));
    for (final id in ids) {
      final base = stock[id]!.baseUnit;
      amounts.putIfAbsent(id, () => base == 'piece' ? '1' : '');
      amountUnits.putIfAbsent(id, () => base);
    }
  }

  int? quantity(String id) {
    final raw = amounts[id];
    if (raw == null) return null;
    final base = stock[id]!.baseUnit;
    final unit = amountUnits[id] ?? base;
    return parseStockAmount(raw, unit);
  }

  String? validate(AppStrings s) {
    if (chooseFlavour) return null;
    if (missing.isNotEmpty) {
      return s.isSi ? 'නොමැති තොග අයිතම ඉවත් කර නැවත තෝරන්න.' : 'Remove or replace the unavailable stock items.';
    }
    if (amounts.isEmpty) return s.selectStockFirst;
    for (final id in amounts.keys) {
      if (quantity(id) != null) continue;
      final p = stock[id]!;
      final name = s.productName(p.nameSi, p.nameEn);
      final unit = amountUnits[id] ?? p.baseUnit;
      return s.isSi ? '$name සඳහා $unit ගණන ඇතුළත් කරන්න.' :
          'Enter how much $name each sale uses (${unit == 'L' ? 'litres' : unit == 'kg' ? 'kg' : unit}).';
    }
    return null;
  }

  List<RecipeLine>? get lines => chooseFlavour ? null : [
    for (final id in amounts.keys)
      RecipeLine(stockItemId: id, qtyInBaseUnit: quantity(id)!, note: _notes[id]),
  ];
}

class RecipeFields extends StatefulWidget {
  final RecipeDraft draft;
  final Future<String?> Function()? createStock;
  const RecipeFields({super.key, required this.draft, this.createStock});

  @override
  State<RecipeFields> createState() => _RecipeFieldsState();
}

class _RecipeFieldsState extends State<RecipeFields> {
  RecipeDraft get draft => widget.draft;

  Future<void> _choose() async {
    FocusScope.of(context).unfocus();
    final selected = await showDialog<Set<String>>(
      context: context,
      builder: (ctx) => _StockPicker(draft: draft, createStock: widget.createStock),
    );
    if (!mounted || selected == null) return;
    setState(() => draft.select(selected));
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>().s;
    final si = s.isSi;
    final amounts = draft.amounts;
    int? possible;
    String? limiting;
    if (draft.validate(s) == null && !draft.chooseFlavour) {
      for (final id in amounts.keys) {
        final count = (draft.available[id] ?? 0) ~/ draft.quantity(id)!;
        if (possible == null || count < possible) {
          possible = count;
          final item = draft.stock[id]!;
          limiting = s.productName(item.nameSi,item.nameEn);
        }
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          si ? '2. එකක් විකුණන විට තොගයෙන් ගන්නා දේ' : '2. Stock used for each sale',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 6),
        if (draft.chooseFlavour) ...[
          Text(s.chooseAtSale),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: () => setState(() => draft.chooseFlavour = false),
            child: Text(si ? 'ස්ථිර රසයක් සහිතව සකසන්න' : 'Use a fixed recipe instead'),
          ),
        ] else ...[
          Text(
            si
                ? 'තොගයෙන් අයිතම තෝරා, එකක් විකුණන විට කොපමණ අඩු වේද යන්න දෙන්න. උදා: අයිස්ක්‍රීම් 100 ml + කෝන් 1 + ටිෂූ 1.'
                : 'Pick stock items, then enter how much each sale uses. Example: 100 ml ice cream + 1 cone + 1 tissue.',
            style: const TextStyle(color: AppTheme.muted, height: 1.45),
          ),
          const SizedBox(height: 16),
          for (final entry in draft.missing.entries)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.warning_amber_rounded, color: AppTheme.berry),
              title: Text(entry.value),
              subtitle: Text(si ? 'තොගයේ නැත' : 'Unavailable stock item'),
              trailing: IconButton(
                tooltip: si ? 'ඉවත් කරන්න' : 'Remove',
                onPressed: () => setState(() => draft.missing.remove(entry.key)),
                icon: const Icon(Icons.close),
              ),
            ),
          for (final id in amounts.keys)
            _amountRow(draft.stock[id]!, s),
          if (amounts.isEmpty && draft.missing.isEmpty) ...[
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppTheme.background, borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  const Icon(Icons.icecream_outlined, color: AppTheme.berry, size: 32),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      si
                          ? 'පළමුව තොගයට අයිස්ක්‍රීම් ටැංකි, කෝන් සහ ටිෂූ එක් කරන්න. පසුව මෙහි තෝරන්න.'
                          : 'First add ice cream tanks, cones and tissues in Inventory. Then choose them here.',
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],
          FilledButton.tonalIcon(
            key: const ValueKey('choose-stock'),
            onPressed: _choose,
            icon: const Icon(Icons.add_rounded),
            label: Text(amounts.isEmpty ? s.chooseStock : (si ? 'තවත් තොගයක් එක් කරන්න' : 'Add more stock')),
          ),
          if (possible != null) ...[
            const SizedBox(height: 14),
            _yield(s, possible, limiting!),
          ],
        ],
      ],
    );
  }

  Widget _yield(AppStrings s, int count, String name) {
    final color = count > 0 ? AppTheme.mint : const Color(0xff985208);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .08), borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(count > 0 ? Icons.check_circle_outline : Icons.info_outline, color: color),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              count > 0 ? s.canMake(count) :
                (s.isSi ? 'විකිණීමට පෙර $name තොගයට එක් කරන්න.' : 'Restock $name before selling.'),
              style: TextStyle(color: color, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  Widget _amountRow(Product p, AppStrings s) {
    final id = p.id;
    final name = s.productName(p.nameSi, p.nameEn);
    final balance = stockQuantityLabel(draft.available[id] ?? 0, p.baseUnit, s.isSi);
    final unitOptions = switch (p.baseUnit) {
      'ml' => const ['ml', 'L'],
      'g' => const ['g', 'kg'],
      _ => const ['piece'],
    };
    draft.amountUnits.putIfAbsent(id, () => p.baseUnit);
    final unit = draft.amountUnits[id]!;
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(name, style: const TextStyle(fontWeight: FontWeight.w700)),
        Text(s.stockAvailable(balance), style: Theme.of(context).textTheme.bodySmall),
      ],
    );
    final remove = IconButton(
      tooltip: s.isSi ? '$name ඉවත් කරන්න' : 'Remove $name',
      onPressed: () => setState(() {
        draft.amounts.remove(id);
        draft.amountUnits.remove(id);
      }),
      icon: const Icon(Icons.close_rounded, size: 20, color: AppTheme.muted),
    );
    final amount = TextFormField(
      key: ValueKey('amount-$id'),
      initialValue: draft.amounts[id],
      onChanged: (value) => setState(() => draft.amounts[id] = value),
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      textInputAction: TextInputAction.next,
      decoration: InputDecoration(
        labelText: s.isSi ? 'එකකට' : 'Per sale',
        floatingLabelBehavior: FloatingLabelBehavior.always,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      ),
    );
    final unitMenu = unitOptions.length == 1
        ? Padding(
            padding: const EdgeInsets.only(left: 8, right: 4),
            child: Text(
              p.baseUnit == 'piece' ? (s.isSi ? 'කැබලි' : 'pcs') : unit,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          )
        : DropdownButton<String>(
            value: unit,
            underline: const SizedBox(),
            items: [
              for (final u in unitOptions) DropdownMenuItem(value: u, child: Text(u)),
            ],
            onChanged: (next) {
              if (next == null) return;
              setState(() => draft.amountUnits[id] = next);
            },
          );
    return Padding(
      key: ValueKey(id),
      padding: const EdgeInsets.only(bottom: 16),
      child: LayoutBuilder(builder: (_, box) {
        final field = Row(
          children: [
            Expanded(child: amount),
            unitMenu,
          ],
        );
        if (box.maxWidth < 360) {
          return Column(children: [
            Row(children: [Expanded(child: details), remove]),
            const SizedBox(height: 8),
            field,
          ]);
        }
        return Row(children: [
          Expanded(child: details),
          const SizedBox(width: 8),
          SizedBox(width: 168, child: field),
          remove,
        ]);
      }),
    );
  }
}

class _StockPicker extends StatefulWidget {
  final RecipeDraft draft;
  final Future<String?> Function()? createStock;
  const _StockPicker({required this.draft, required this.createStock});

  @override
  State<_StockPicker> createState() => _StockPickerState();
}

class _StockPickerState extends State<_StockPicker> {
  late final selected = widget.draft.amounts.keys.toSet();
  final search = TextEditingController();

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final app = context.read<AppState>();
    final id = await widget.createStock!();
    if (!mounted || id == null) return;
    await widget.draft.loadStock(app);
    if (!mounted) return;
    setState(() {
      selected.add(id);
      search.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>().s;
    final query = search.text.toLowerCase().trim();
    final stock = widget.draft.stock.values.where((p) =>
        '${p.nameEn} ${p.nameSi} ${p.sku}'.toLowerCase().contains(query)).toList();
    return Dialog(
      insetPadding: const EdgeInsets.all(12),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 680),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20,12,10,6),
              child: Row(children: [
                Expanded(child: Text(s.chooseStock, style: Theme.of(context).textTheme.titleLarge)),
                IconButton(tooltip: s.close, onPressed: () => Navigator.pop(context),icon: const Icon(Icons.close)),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16,0,16,8),
              child: TextField(
                key: const ValueKey('search-stock'),
                controller: search,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: s.searchStock, prefixIcon: const Icon(Icons.search),
                  suffixIcon: query.isEmpty ? null : IconButton(
                    icon: const Icon(Icons.close),
                    tooltip: s.clearCart,
                    onPressed: () => setState(search.clear),
                  ),
                ),
              ),
            ),
            Expanded(
              child: stock.isEmpty
                  ? ListView(padding: const EdgeInsets.all(20), children: [
                      Text(widget.draft.stock.isEmpty && widget.createStock == null
                        ? (s.isSi ? 'හිමිකරුට තොග අයිතම එක් කිරීමට කියන්න.' : 'Ask the owner to add stock items first.')
                        : (s.isSi ? 'තොග අයිතම නැත' : 'No stock items found')),
                    ])
                  : ListView.builder(
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    itemCount: stock.length,
                    itemBuilder: (_, index) {
                      final p = stock[index];
                      final qty = widget.draft.available[p.id] ?? 0;
                      final balance = stockQuantityLabel(qty, p.baseUnit, s.isSi);
                      return CheckboxListTile(
                        key: ValueKey('pick-${p.id}'),
                        value: selected.contains(p.id),
                        secondary: StockIcon(p),
                        title: Text(s.productName(p.nameSi, p.nameEn),
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Text(s.stockAvailable(balance)),
                        onChanged: (checked) => setState(() {
                          if (checked == true) {
                            selected.add(p.id);
                          } else {
                            selected.remove(p.id);
                          }
                        }),
                      );
                    },
                  ),
            ),
            const Divider(),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(children: [
                if (widget.createStock != null)
                  Expanded(child: TextButton(
                    onPressed: _add, child: Text(s.newStockItem, textAlign: TextAlign.center),
                  )),
                Expanded(child: FilledButton(
                  key: const ValueKey('apply-stock'),
                  onPressed: () => Navigator.pop(context,selected),
                  child: Text(s.isSi ? 'හරි (${selected.length})' : 'Done (${selected.length})'),
                )),
              ]),
            ),
          ],
        ),
      ),
    );
  }
}
