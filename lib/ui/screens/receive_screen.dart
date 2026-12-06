import 'package:flutter/material.dart';
import 'package:flutter_zxing/scanner.dart';
import 'package:provider/provider.dart';

import '../../app_state.dart';
import '../../core/barcode_util.dart';
import '../../data/db/app_database.dart';
import '../../services/stock_service.dart';
import '../theme/app_theme.dart';

class ReceiveScreen extends StatefulWidget {
  const ReceiveScreen({super.key});

  @override
  State<ReceiveScreen> createState() => _ReceiveScreenState();
}

class _ReceiveScreenState extends State<ReceiveScreen> {
  final List<ReceiveDraftLine> draft = [];
  bool paused = false;
  String? lastCode;
  final qtyCtrl = TextEditingController(text: '1');
  final manualCtrl = TextEditingController();

  Future<void> _handleCode(String raw) async {
    if (paused) return;
    final app = context.read<AppState>();
    final s = app.s;
    if (!BarcodeUtil.looksLikeProductCode(raw)) {
      app.flashError(s.paymentOrUnknown);
      return;
    }
    final pack = await app.stock.findPackByBarcode(raw);
    if (pack == null) {
      final link = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(s.unknownCode),
          content: Text(s.linkProduct(BarcodeUtil.normalize(raw))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(s.no)),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(s.search)),
          ],
        ),
      );
      if (link == true && mounted) await _manualLookup(prefill: raw);
      return;
    }
    setState(() {
      paused = true;
      lastCode = raw;
    });
    final packs = int.tryParse(qtyCtrl.text.trim()) ?? 1;
    if (!mounted) return;
    final line = await _composeReceiveLine(
      pack: pack,
      packsEntered: packs,
      barcodeUsed: BarcodeUtil.normalize(raw),
    );
    if (line != null) {
      setState(() => draft.add(line));
      app.flashOk(s.draftAdded);
    }
    setState(() => paused = false);
  }

  Future<ReceiveDraftLine?> _composeReceiveLine({
    required Pack pack,
    required int packsEntered,
    String? barcodeUsed,
  }) async {
    final app = context.read<AppState>();
    final s = app.s;
    final priceCtrl = TextEditingController(text: '0');
    final expiryCtrl = TextEditingController();
    final supplierCtrl = TextEditingController();
    var perPackage = true;
    var expiryKnown = false;
    final confirmed = await showDialog<ReceiveDraftLine>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setLocal) {
            final price = int.tryParse(priceCtrl.text.trim()) ?? 0;
            final totalCost = perPackage ? price * packsEntered : price;
            final base = packsEntered * pack.unitsPerPack;
            return AlertDialog(
              title: Text(s.isSi ? 'තොගය ලබා ගන්න' : 'Receive stock'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      s.isSi
                          ? '$packsEntered × ${pack.unitsPerPack} = $base (පැකට් ප්‍රමාණය වෙනම, තොගය වෙනම)'
                          : '$packsEntered packs × ${pack.unitsPerPack} = $base base units',
                    ),
                    const SizedBox(height: 10),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        s.isSi ? 'මිල එක් පැකට්ටුවකට' : 'Price is per package',
                      ),
                      value: perPackage,
                      onChanged: (v) => setLocal(() => perPackage = v),
                    ),
                    TextField(
                      controller: priceCtrl,
                      keyboardType: TextInputType.number,
                      onChanged: (_) => setLocal(() {}),
                      decoration: InputDecoration(
                        labelText: perPackage
                            ? (s.isSi ? 'පැකට් මිල (cents)' : 'Price per package (cents)')
                            : (s.isSi ? 'සම්පූර්ණ මිල (cents)' : 'Total delivery price (cents)'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      s.isSi
                          ? 'එකතු පිරිවැය: $totalCost · පදනම: $base'
                          : 'Total cost: $totalCost · Base qty: $base',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(s.isSi ? 'කල් ඉකුත් දිනය දන්නවා' : 'Expiry date known'),
                      value: expiryKnown,
                      onChanged: (v) => setLocal(() => expiryKnown = v),
                    ),
                    if (expiryKnown)
                      TextField(
                        controller: expiryCtrl,
                        decoration: InputDecoration(
                          labelText: s.isSi ? 'කල් ඉකුත් (yyyy-MM-dd)' : 'Expiry (yyyy-MM-dd)',
                        ),
                      ),
                    TextField(
                      controller: supplierCtrl,
                      decoration: InputDecoration(
                        labelText: s.isSi ? 'සැපයුම්කරු (විකල්ප)' : 'Supplier (optional)',
                      ),
                    ),
                    Text(
                      s.isSi
                          ? 'උදා: කිරි 100×100ml, ටොෆී 3×50, මාළු බනිස් 4×12'
                          : 'Ex: milk 100×100ml, toffee 3×50, fish buns 4×12',
                      style: const TextStyle(color: AppTheme.muted, fontSize: 12),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(s.cancel),
                ),
                FilledButton(
                  onPressed: () async {
                    final line = await app.stock.previewReceive(
                      pack: pack,
                      packsEntered: packsEntered,
                      barcodeUsed: barcodeUsed,
                      batchExpiry: expiryKnown ? expiryCtrl.text.trim() : null,
                      expiryKnown: expiryKnown,
                      priceIsPerPackage: perPackage,
                      priceEnteredCents: int.tryParse(priceCtrl.text.trim()) ?? 0,
                      supplierName: supplierCtrl.text.trim().isEmpty
                          ? null
                          : supplierCtrl.text.trim(),
                    );
                    if (ctx.mounted) Navigator.pop(ctx, line);
                  },
                  child: Text(s.addToDraft),
                ),
              ],
            );
          },
        );
      },
    );
    return confirmed;
  }

  Future<void> _manualLookup({String? prefill}) async {
    final app = context.read<AppState>();
    final s = app.s;
    final packs = await app.db.select(app.db.packs).get();
    final products = await app.db.select(app.db.products).get();
    final byId = {for (final p in products) p.id: p};
    if (!mounted) return;
    final pack = await showDialog(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(s.pickProduct),
        children: [
          for (final p in packs)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, p),
              child: Text(
                '${s.productName(byId[p.productId]?.nameSi ?? p.labelSi, byId[p.productId]?.nameEn ?? p.label)} (${p.unitsPerPack})',
              ),
            ),
        ],
      ),
    );
    if (pack == null) return;
    if (prefill != null) {
      await app.stock.linkBarcode(
        session: app.session!,
        rawCode: prefill,
        packId: pack.id,
      );
    }
    final n = int.tryParse(qtyCtrl.text.trim()) ?? 1;
    final line = await _composeReceiveLine(
      pack: pack,
      packsEntered: n,
      barcodeUsed: prefill,
    );
    if (line != null) setState(() => draft.add(line));
  }

  Future<void> _confirm() async {
    final app = context.read<AppState>();
    if (draft.isEmpty) return;
    try {
      final id = await app.stock.confirmReceive(session: app.session!, lines: List.of(draft));
      setState(() => draft.clear());
      app.flashOk(app.s.receivedOk(id));
    } catch (e) {
      app.flashError(e.toString());
    }
  }

  void _cancelDraft() {
    setState(() => draft.clear());
    context.read<AppState>().flashOk(context.read<AppState>().s.draftCancelled);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final s = app.s;
    if (app.session == null || !app.session!.isOwner) {
      return Center(child: Text(s.ownerOnlyReceive));
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                s.scanWithWebcam,
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
              ),
              const SizedBox(height: 4),
              Text(
                s.scanHintWebcam,
                style: const TextStyle(color: AppTheme.muted, fontSize: 13),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: qtyCtrl,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: s.packQty,
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: manualCtrl,
                      decoration: InputDecoration(
                        labelText: s.typeCode,
                        border: const OutlineInputBorder(),
                      ),
                      onSubmitted: _handleCode,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.search),
                    onPressed: () => _handleCode(manualCtrl.text),
                  ),
                  TextButton(onPressed: () => _manualLookup(), child: Text(s.byName)),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          flex: 2,
          child: paused
              ? Center(child: Text(s.scanPaused))
              : ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: BarcodeScanner(
                    template: const ScannerTemplate.minimal(),
                    onDetect: (capture) {
                      final code = capture.barcode.text;
                      if (code.isNotEmpty && code != lastCode) {
                        _handleCode(code);
                      }
                    },
                  ),
                ),
        ),
        Expanded(
          child: ListView(
            children: [
              for (final l in draft)
                ListTile(
                  title: Text(s.productName(l.product.nameSi, l.product.nameEn)),
                  subtitle: Text(
                    '+${l.baseQty} ${s.unitWord(l.product.baseUnit)} · '
                    '${l.packsEntered}×${l.pack.unitsPerPack} · '
                    'cost ${l.costCents}'
                    '${l.trackUnopenedPacks ? ' · unopened ${l.packsEntered}' : ''}'
                    '${l.expiryKnown && l.batchExpiry != null ? ' · exp ${l.batchExpiry}' : ' · expiry unknown'}'
                    ' (${l.oldBalance} → ${l.newBalance})'
                    ' · ≈${l.equivalentPacksEstimate} packs (est.)',
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton(onPressed: _cancelDraft, child: Text(s.cancel)),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton(onPressed: _confirm, child: Text(s.confirmReceive)),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
