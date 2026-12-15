import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_state.dart';
import '../../core/barcode_util.dart';
import '../../core/money.dart';
import '../../data/db/app_database.dart';
import '../../l10n/app_strings.dart';
import '../../services/auth_service.dart';
import '../../services/stock_service.dart';
import '../theme/app_theme.dart';
import '../widgets/pack_quantity_fields.dart';
import '../widgets/receive_stock_dialog.dart';
import '../widgets/stock_picker.dart';
import '../widgets/webcam_barcode_sheet.dart';
import '../widgets/workspace_widgets.dart';

class ReceiveScreen extends StatefulWidget {
  const ReceiveScreen({super.key});

  @override
  State<ReceiveScreen> createState() => _ReceiveScreenState();
}

class _ReceiveScreenState extends State<ReceiveScreen> {
  final _draft = <ReceiveDraftLine>[];
  final _code = TextEditingController();
  bool _busy = false;
  String? _success;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function(AppState) operation) async {
    if (_busy) return;
    final app = context.read<AppState>();
    setState(() {
      _busy = true;
      _error = null;
      _success = null;
    });
    try {
      await operation(app);
    } catch (e) {
      _error = e is AuthException && app.s.isSi ? e.messageSi : e.toString();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _scan() async {
    final s = context.read<AppState>().s;
    final raw = await showWebcamBarcodeSheet(
      context,
      title: s.receive,
      hint: s.scanHintWebcam,
    );
    if (raw != null && mounted) await _pick(raw);
  }

  Future<void> _pick([String? raw]) => _run((app) async {
    FocusScope.of(context).unfocus();
    final s = app.s;
    final code = raw == null ? null : BarcodeUtil.normalize(raw);
    if (code != null && !BarcodeUtil.looksLikeProductCode(code)) {
      _error = s.paymentOrUnknown;
      return;
    }
    final items = await app.inventory.listStockItems();
    final products = {
      for (final p in items)
        if (p.shopId == app.session!.shop.id) p.id: p,
    };
    Pack? pack;
    var linkCode = false;
    if (code != null) {
      pack = await app.stock.findPackByBarcode(code);
      if (!mounted) return;
      if (pack == null) {
        linkCode = true;
        for (final line in _draft) {
          if (line.barcodeUsed == code) pack = line.pack;
        }
        if (pack == null) {
          final link = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              scrollable: true,
              title: Text(s.unknownCode),
              content: Text(s.linkProduct(code)),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text(s.no),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text(s.search),
                ),
              ],
            ),
          );
          if (link != true) return;
        }
      }
    }
    if (pack == null) {
      final packs = await app.db.select(app.db.packs).get();
      if (!mounted) return;
      final entries =
          packs
              .where((p) => p.isActive && products.containsKey(p.productId))
              .toList()
            ..sort(
              (a, b) => products[a.productId]!.nameEn.compareTo(
                products[b.productId]!.nameEn,
              ),
            );
      pack = await pickInventoryEntry<Pack>(
        context,
        title: s.chooseStock,
        entries: entries,
        productOf: (p) => products[p.productId]!,
        detail: (p) => stockQuantityLabel(
          p.unitsPerPack,
          products[p.productId]!.baseUnit,
          s.isSi,
        ),
      );
    }
    if (!mounted || pack == null) return;
    final product = products[pack.productId];
    if (product == null || !pack.isActive) {
      _error = s.isSi
          ? 'සක්‍රීය තොග අයිතමයක කේතයක් භාවිත කරන්න.'
          : 'Use a barcode for an active stock item.';
      return;
    }
    await _compose(product, pack, code, linkCode);
  });

  Future<void> _compose(
    Product product,
    Pack pack,
    String? code,
    bool linkCode, {
    ReceiveDraftLine? editing,
  }) async {
    final pending = _draft
        .where((line) => line.product.id == product.id && line != editing)
        .fold(0, (qty, line) => qty + line.baseQty);
    final line = await showReceiveLine(
      context,
      product: product,
      pack: pack,
      pendingQty: pending,
      barcode: code,
      linkBarcode: linkCode,
      editing: editing,
    );
    if (line == null || !mounted) return;
    if (editing == null) {
      _draft.add(line);
      _code.clear();
    } else {
      _draft[_draft.indexOf(editing)] = line;
    }
  }

  Future<void> _confirm() => _run((app) async {
    if (_draft.isEmpty) return;
    await app.stock.confirmReceive(
      session: app.session!,
      lines: List.of(_draft),
    );
    if (!mounted) return;
    _draft.clear();
    _success = app.s.isSi
        ? 'තොගය එකතු විය.'
        : 'Delivery saved. Stock has been updated.';
    app.flashOk(_success!);
  });

  Future<void> _discard({bool leave = false}) async {
    final s = context.read<AppState>().s;
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          s.isSi ? 'ලැයිස්තුව ඉවත් කරන්නද?' : 'Discard this delivery?',
        ),
        content: Text(
          s.isSi ? 'කිසිවක් තොගයට එකතු නොවේ.' : 'No stock will be added.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(s.isSi ? 'ඉවත් කරන්න' : 'Discard'),
          ),
        ],
      ),
    );
    if (discard != true || !mounted) return;
    setState(() {
      _draft.clear();
      _success = s.draftCancelled;
      _error = null;
    });
    if (leave) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final s = app.s;
    if (app.session?.isOwner != true) {
      return Center(child: Text(s.ownerOnlyReceive));
    }
    return PopScope(
      canPop: !_busy && _draft.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_busy && _draft.isNotEmpty) _discard(leave: true);
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 900;
          return Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1100),
              child: ListView(
                padding: EdgeInsets.all(wide ? 28 : 14),
                children: [
                  WorkspaceHeading(
                    title: s.receive,
                    subtitle: s.isSi
                        ? 'ලැබුණු භාණ්ඩ තෝරා ප්‍රමාණ පරීක්ෂා කර තහවුරු කරන්න.'
                        : 'Choose the items you received, check the quantities, then confirm.',
                  ),
                  if (_error != null)
                    WorkspaceNotice(message: _error!, error: true),
                  if (_success != null) WorkspaceNotice(message: _success!),
                  if (wide)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(width: 360, child: _entryPanel(s)),
                        const SizedBox(width: 20),
                        Expanded(child: _deliveryPanel(s)),
                      ],
                    )
                  else ...[
                    _entryPanel(s),
                    const SizedBox(height: 16),
                    _deliveryPanel(s),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _entryPanel(AppStrings s) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton.icon(
            onPressed: _busy ? null : () => _pick(),
            icon: const Icon(Icons.search),
            label: Text(s.chooseStock),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: _busy ? null : _scan,
            icon: const Icon(Icons.qr_code_scanner_rounded),
            label: Text(s.isSi ? 'බාර්කෝඩ් ස්කෑන් කරන්න' : 'Scan barcode'),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _code,
            enabled: !_busy,
            decoration: InputDecoration(
              labelText: s.typeCode,
              suffixIcon: IconButton(
                tooltip: s.search,
                icon: const Icon(Icons.arrow_forward_rounded),
                onPressed: _busy ? null : () => _pick(_code.text),
              ),
            ),
            onSubmitted: _pick,
          ),
        ],
      ),
    ),
  );

  Widget _deliveryPanel(AppStrings s) {
    final si = s.isSi;
    final total = _draft.fold(0, (sum, line) => sum + line.costCents);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              si ? 'ලැබුණු භාණ්ඩ' : 'This delivery',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 14),
            if (_draft.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  si
                      ? 'භාණ්ඩ තෝරා ලැයිස්තුවට එක් කරන්න.'
                      : 'Choose a stock item to add it here.',
                  style: const TextStyle(color: AppTheme.muted),
                  textAlign: TextAlign.center,
                ),
              )
            else ...[
              for (final line in _draft) ...[
                const Divider(),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: _line(s, line),
                ),
              ],
              const Divider(),
              const SizedBox(height: 14),
              if (total > 0)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    '${si ? 'සටහන් කළ පිරිවැය' : 'Recorded cost'}   ${Money(total).lkrLabel}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              FilledButton.icon(
                onPressed: _busy ? null : _confirm,
                icon: const Icon(Icons.check),
                label: Text(si ? 'තොගයට එක් කරන්න' : 'Confirm delivery'),
              ),
              TextButton(
                onPressed: _busy ? null : _discard,
                child: Text(si ? 'ලැයිස්තුව ඉවත් කරන්න' : 'Discard delivery'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _line(AppStrings s, ReceiveDraftLine line) {
    final product = line.product;
    final unit = product.baseUnit;
    String label(int qty) => stockQuantityLabel(qty, unit, s.isSi);
    final details = [
      '${line.packsEntered} × ${label(line.pack.unitsPerPack)} = ${label(line.baseQty)}',
      if (line.costCents > 0) Money(line.costCents).lkrLabel,
      if (line.batchExpiry != null)
        '${s.isSi ? 'කල් ඉකුත්' : 'Expires'} ${line.batchExpiry}',
      if (line.supplierName != null) line.supplierName!,
    ];
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                s.productName(product.nameSi, product.nameEn),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              Text(
                details.join(' · '),
                style: const TextStyle(color: AppTheme.muted),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: s.editItem,
          onPressed: _busy
              ? null
              : () => _run(
                  (_) => _compose(
                    product,
                    line.pack,
                    line.barcodeUsed,
                    line.linkBarcodeOnReceive,
                    editing: line,
                  ),
                ),
          icon: const Icon(Icons.edit_outlined),
        ),
        IconButton(
          tooltip: s.isSi ? 'ඉවත් කරන්න' : 'Remove',
          onPressed: _busy ? null : () => setState(() => _draft.remove(line)),
          icon: const Icon(Icons.close_rounded),
        ),
      ],
    );
  }
}
