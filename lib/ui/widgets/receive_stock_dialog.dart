import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_state.dart';
import '../../core/colombo_time.dart';
import '../../core/money.dart';
import '../../data/db/app_database.dart';
import '../../services/auth_service.dart';
import '../../services/stock_service.dart';
import '../theme/app_theme.dart';
import 'pack_quantity_fields.dart';

/// Single-item path shared by stock rows and any other quick restock action.
Future<bool> receiveStock(BuildContext context, Product product) async {
  final app = context.read<AppState>();
  if (app.session?.isOwner != true) return false;
  final packs = await app.stock.packsForProduct(product.id);
  if (!context.mounted) return false;
  if (packs.isEmpty) {
    app.flashError(app.s.isSi ? 'පැකට් නැත' : 'No pack set for this item');
    return false;
  }
  final pack = packs.firstWhere(
    (p) => p.isDefaultSell,
    orElse: () => packs.first,
  );
  final line = await showReceiveLine(
    context,
    product: product,
    pack: pack,
    saveImmediately: true,
  );
  if (line == null) return false;
  final name = app.s.productName(product.nameSi, product.nameEn);
  app.flashOk(
    '$name  +${stockQuantityLabel(line.baseQty, product.baseUnit, app.s.isSi)}',
  );
  return true;
}

Future<ReceiveDraftLine?> showReceiveLine(
  BuildContext context, {
  required Product product,
  required Pack pack,
  ReceiveDraftLine? editing,
  int pendingQty = 0,
  String? barcode,
  bool linkBarcode = false,
  bool saveImmediately = false,
}) async {
  final app = context.read<AppState>();
  final balance = await app.catalog.balanceOf(product.id);
  if (!context.mounted) return null;
  return showDialog<ReceiveDraftLine>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ReceiveDialog(
      product: product,
      pack: pack,
      balance: balance + pendingQty,
      editing: editing,
      barcode: barcode,
      linkBarcode: linkBarcode,
      saveImmediately: saveImmediately,
    ),
  );
}

class _ReceiveDialog extends StatefulWidget {
  const _ReceiveDialog({
    required this.product,
    required this.pack,
    required this.balance,
    required this.editing,
    required this.barcode,
    required this.linkBarcode,
    required this.saveImmediately,
  });
  final Product product;
  final Pack pack;
  final int balance;
  final ReceiveDraftLine? editing;
  final String? barcode;
  final bool linkBarcode;
  final bool saveImmediately;

  @override
  State<_ReceiveDialog> createState() => _ReceiveDialogState();
}

class _ReceiveDialogState extends State<_ReceiveDialog> {
  late final PackQuantity _initial = PackQuantity(
    packs: widget.editing?.packsEntered ?? 1,
    unitsPerPack: widget.pack.unitsPerPack,
  );
  late PackQuantity? _quantity = _initial;
  late bool _perPack = widget.editing?.priceIsPerPackage ?? true;
  late String? _expiry = widget.editing?.batchExpiry;
  late String _supplier = widget.editing?.supplierName ?? '';
  late final String _initialCost = (widget.editing?.priceEnteredCents ?? 0) == 0
      ? ''
      : Money(widget.editing!.priceEnteredCents).formatted;
  late int? _price = widget.editing?.priceEnteredCents ?? 0;
  bool _busy = false;
  String? _error;

  Future<void> _selectExpiry() async {
    final today = ColomboTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _expiry == null ? today : DateTime.parse(_expiry!),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null && mounted) {
      setState(() => _expiry = ColomboTime.businessDate(picked));
    }
  }

  Future<void> _submit() async {
    final app = context.read<AppState>();
    final q = _quantity;
    final price = _price;
    if (q == null || price == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final line = await app.stock.previewReceive(
        pack: widget.pack,
        packsEntered: q.packs,
        unitsPerPackOverride: q.unitsPerPack,
        priceIsPerPackage: _perPack,
        priceEnteredCents: price,
        barcodeUsed: widget.barcode,
        linkBarcodeOnReceive: widget.linkBarcode,
        batchExpiry: _expiry,
        supplierName: _supplier.trim().isEmpty ? null : _supplier.trim(),
      );
      if (!mounted) return;
      if (widget.saveImmediately) {
        await app.stock.confirmReceive(session: app.session!, lines: [line]);
      }
      if (mounted) Navigator.pop(context, line);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e is AuthException && app.s.isSi
              ? e.messageSi
              : e.toString();
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>().s;
    final si = s.isSi;
    final product = widget.product;
    final q = _quantity;
    final price = _price;
    final isExpired =
        _expiry != null && _expiry!.compareTo(ColomboTime.businessDate()) < 0;
    String label(int amount) =>
        stockQuantityLabel(amount, product.baseUnit, si);

    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        scrollable: true,
        insetPadding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
        title: Text(s.productName(product.nameSi, product.nameEn)),
        content: SizedBox(
          width: 450,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                si ? 'ලැබුණු තොගය' : 'Quantity received',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 14),
              PackQuantityFields(
                baseUnit: product.baseUnit,
                initialPacks: _initial.packs,
                initialUnitsPerPack: _initial.unitsPerPack,
                onChanged: (value) => setState(() => _quantity = value),
              ),
              if (q != null) ...[
                const SizedBox(height: 8),
                Text(
                  '${si ? 'මුළු තොගය' : 'On hand'}   ${label(widget.balance)}  →  ${label(widget.balance + q.total)}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ],
              const SizedBox(height: 20),
              const Divider(),
              const SizedBox(height: 16),
              Text(
                si ? 'අමතර විස්තර (විකල්ප)' : 'Delivery details (optional)',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 14),
              TextFormField(
                initialValue: _initialCost,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: _perPack
                      ? (si ? 'පැකට් එකක මිල' : 'Cost per pack')
                      : (si ? 'මුළු මිල' : 'Total cost'),
                  prefixText: 'Rs. ',
                  hintText: '0.00',
                  errorText: price == null
                      ? (si
                            ? 'නිවැරදි මිල ඇතුළත් කරන්න'
                            : 'Enter a price like 250.50')
                      : null,
                ),
                onChanged: (value) {
                  final text = value.trim();
                  setState(
                    () => _price = text.isEmpty
                        ? 0
                        : Money.tryAmount(text)?.cents,
                  );
                },
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(si ? 'සියලු පැකට්වල මිල' : 'Cost covers all packs'),
                value: !_perPack,
                onChanged: (value) => setState(() => _perPack = value != true),
              ),
              if (price != null && price > 0 && q != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    '${si ? 'එකතුව' : 'Total'}   ${Money(price * (_perPack ? q.packs : 1)).lkrLabel}',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _selectExpiry,
                      icon: const Icon(Icons.event_outlined, size: 20),
                      label: Text(
                        _expiry == null
                            ? (si ? 'කල් ඉකුත් වන දිනය' : 'Add expiry date')
                            : '${si ? 'කල් ඉකුත්' : 'Expires'}  $_expiry',
                      ),
                    ),
                  ),
                  if (_expiry != null)
                    IconButton(
                      onPressed: () => setState(() => _expiry = null),
                      tooltip: si ? 'දිනය ඉවත් කරන්න' : 'Remove expiry date',
                      icon: const Icon(Icons.close),
                    ),
                ],
              ),
              if (isExpired)
                Text(
                  si
                      ? 'කල් ඉකුත් වූ තොගය විකිණිය නොහැක.'
                      : 'This stock has expired and cannot be sold.',
                  style: const TextStyle(color: AppTheme.berry),
                ),
              const SizedBox(height: 14),
              TextFormField(
                initialValue: _supplier,
                onChanged: (value) => _supplier = value,
                decoration: InputDecoration(
                  labelText: si ? 'සැපයුම්කරු' : 'Supplier',
                ),
              ),
              if (_error != null)
                Text(_error!, style: const TextStyle(color: AppTheme.berry)),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: _busy || q == null || price == null ? null : _submit,
            child: Text(
              widget.saveImmediately
                  ? s.addStock
                  : widget.editing != null
                  ? s.save
                  : (si ? 'ලැයිස්තුවට එක් කරන්න' : 'Add to delivery'),
            ),
          ),
        ],
      ),
    );
  }
}
