import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../app_state.dart';
import '../theme/app_theme.dart';

/// Parse without rounding a partial piece, gram or millilitre into stock.
int? parseStockAmount(String text, String unit) {
  final value = text.trim();
  final largeUnit = unit == 'kg' || unit.toLowerCase() == 'l';
  if (!largeUnit && !const {'ml', 'g', 'piece'}.contains(unit)) return null;
  final format = largeUnit
      ? RegExp(r'^(?:\d{1,9}(?:\.\d{0,3})?|\.\d{1,3})$')
      : RegExp(r'^\d{1,9}$');
  if (!format.hasMatch(value)) return null;
  final parts = value.split('.');
  final whole = int.parse(parts.first.isEmpty ? '0' : parts.first);
  final fraction = parts.length == 1
      ? 0
      : int.parse(parts.last.padRight(3, '0'));
  final result = largeUnit ? whole * 1000 + fraction : whole;
  return result > 0 && result <= 999999999 ? result : null;
}

String _asThousands(int value) {
  final digits = (value.abs() % 1000).toString().padLeft(3, '0');
  return '${value ~/ 1000}.$digits'.replaceFirst(RegExp(r'\.?0+$'), '');
}

String stockQuantityLabel(int qty, String baseUnit, bool isSi) {
  if (baseUnit == 'piece') {
    final unit = isSi ? 'කැබලි' : (qty == 1 ? 'piece' : 'pieces');
    return '$qty $unit';
  }
  if (qty.abs() >= 1000 && (baseUnit == 'g' || baseUnit == 'ml')) {
    return '${_asThousands(qty)} ${baseUnit == 'g' ? 'kg' : 'L'}';
  }
  return '$qty $baseUnit';
}

class PackQuantity {
  const PackQuantity({required this.packs, required this.unitsPerPack});

  final int packs;
  final int unitsPerPack;
  int get total => packs * unitsPerPack;
}

/// Shared by the opening stock form and subsequent deliveries. Each pack
/// stores a whole number of base units, even when entered in litres or kg.
class PackQuantityFields extends StatefulWidget {
  const PackQuantityFields({
    super.key,
    required this.baseUnit,
    this.initialPacks = 1,
    this.initialUnitsPerPack = 1,
    this.allowZero = false,
    required this.onChanged,
  });

  final String baseUnit;
  final int initialPacks;
  final int initialUnitsPerPack;
  final bool allowZero;
  final ValueChanged<PackQuantity?> onChanged;

  @override
  State<PackQuantityFields> createState() => _PackQuantityFieldsState();
}

class _PackQuantityFieldsState extends State<PackQuantityFields> {
  final _count = TextEditingController();
  final _size = TextEditingController();
  late String _unit;

  String? get _largeUnit => switch (widget.baseUnit) {
    'ml' => 'L',
    'g' => 'kg',
    _ => null,
  };

  void _reset() {
    final units = widget.initialUnitsPerPack;
    final large = _largeUnit != null && units >= 1000;
    _unit = large ? _largeUnit! : widget.baseUnit;
    _count.text = '${widget.initialPacks}';
    _size.text = large ? _asThousands(units) : '$units';
  }

  @override
  void initState() {
    super.initState();
    _reset();
  }

  @override
  void didUpdateWidget(PackQuantityFields oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.baseUnit != widget.baseUnit) _reset();
  }

  @override
  void dispose() {
    _count.dispose();
    _size.dispose();
    super.dispose();
  }

  PackQuantity? get _quantity {
    final packs = widget.allowZero && _count.text.trim() == '0'
        ? 0
        : parseStockAmount(_count.text, 'piece');
    final size = parseStockAmount(_size.text, _unit);
    if (packs == null || size == null || packs * size > 999999999) return null;
    return PackQuantity(packs: packs, unitsPerPack: size);
  }

  void _changed(String _) {
    setState(() {});
    widget.onChanged(_quantity);
  }

  @override
  Widget build(BuildContext context) {
    final si = context.watch<AppState>().s.isSi;
    final quantity = _quantity;
    final count = TextField(
      key: const ValueKey('pack-count'),
      controller: _count,
      keyboardType: TextInputType.number,
      textInputAction: TextInputAction.next,
      onChanged: _changed,
      onTap: () => _count.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _count.text.length,
      ),
      decoration: InputDecoration(labelText: si ? 'පැකට් ගණන' : 'Packs'),
    );
    final size = Row(
      children: [
        Expanded(
          child: TextField(
            key: const ValueKey('pack-size'),
            controller: _size,
            keyboardType: TextInputType.numberWithOptions(
              decimal: _largeUnit != null,
            ),
            onChanged: _changed,
            onTap: () => _size.selection = TextSelection(
              baseOffset: 0,
              extentOffset: _size.text.length,
            ),
            decoration: InputDecoration(
              labelText: widget.baseUnit == 'piece'
                  ? (si ? 'පැකට් එකක කැබලි' : 'Pieces per pack')
                  : (si ? 'එකක ප්‍රමාණය' : 'Pack size'),
            ),
          ),
        ),
        if (_largeUnit != null) ...[
          const SizedBox(width: 8),
          SizedBox(
            width: 96,
            child: DropdownButtonFormField<String>(
              key: ValueKey(widget.baseUnit),
              initialValue: _unit,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: si ? 'ඒකකය' : 'Unit',
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 16,
                ),
              ),
              items: [
                for (final unit in [widget.baseUnit, _largeUnit!])
                  DropdownMenuItem(value: unit, child: Text(unit)),
              ],
              onChanged: (value) {
                if (value == null) return;
                _unit = value;
                _changed(value);
              },
            ),
          ),
        ],
      ],
    );
    final color = quantity == null ? AppTheme.berry : AppTheme.mint;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (_, constraints) {
            if (constraints.maxWidth < 360) {
              return Column(
                children: [count, const SizedBox(height: 14), size],
              );
            }
            return Row(
              children: [
                Expanded(flex: 2, child: count),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8),
                  child: Icon(Icons.close, color: AppTheme.muted, size: 16),
                ),
                Expanded(flex: _largeUnit == null ? 3 : 4, child: size),
              ],
            );
          },
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
          decoration: BoxDecoration(
            color: color.withValues(alpha: .08),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Semantics(
            liveRegion: true,
            child: Text(
              quantity == null
                  ? (si
                        ? 'පැකට් ගණන සහ එක් පැකට්ටුවක ප්‍රමාණය පරීක්ෂා කරන්න.'
                        : 'Check the pack count and size. Use whole ${widget.baseUnit == 'piece' ? 'pieces' : widget.baseUnit}.')
                  : _summary(quantity, si),
              style: TextStyle(
                color: color,
                fontWeight: FontWeight.w700,
                height: 1.4,
              ),
            ),
          ),
        ),
        if (widget.baseUnit == 'piece') ...[
          const SizedBox(height: 6),
          Text(
            si
                ? 'තනි කැබලි සඳහා එක් පැකට්ටුවකට 1 යොදන්න.'
                : 'For loose items, use 1 piece per pack.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ],
    );
  }

  String _summary(PackQuantity q, bool si) {
    final base = widget.baseUnit;
    final size = stockQuantityLabel(q.unitsPerPack, base, si);
    final total = stockQuantityLabel(q.total, base, si);
    final detail = q.total >= 1000 && base != 'piece'
        ? ' (${NumberFormat.decimalPattern('en').format(q.total)} $base)'
        : '';
    return '${q.packs} × $size = $total$detail';
  }
}
