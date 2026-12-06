import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_state.dart';
import '../../services/receipt_service.dart';
import '../theme/app_theme.dart';
import '../widgets/lang_toggle.dart';
import '../widgets/workspace_widgets.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final urlCtrl = TextEditingController();
  final billCtrl = TextEditingController();
  final printerCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final url = await context.read<AppState>().syncClient.baseUrl();
    if (mounted) urlCtrl.text = url;
  }

  @override
  void dispose() {
    urlCtrl.dispose();
    billCtrl.dispose();
    printerCtrl.dispose();
    super.dispose();
  }

  Future<void> _showLastReceipt() async {
    final app = context.read<AppState>();
    final s = app.s;
    final id = app.lastSaleId;
    if (id == null) {
      app.flashError(s.noLastReceipt);
      return;
    }
    try {
      await app.receipts.previewPdf(id, isSi: s.isSi);
    } catch (e) {
      app.flashError(e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final s = app.s;
    final owner = app.session?.isOwner == true;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1120),
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            WorkspaceHeading(
              title: s.settings,
              subtitle: s.isSi
                  ? 'භාෂාව සහ රිසිට් පහසුවෙන් සොයන්න.'
                  : 'Language and receipts stay easy to find.',
            ),
            if (app.lastError?.isNotEmpty == true)
              WorkspaceNotice(message: app.lastError!, error: true),
            if (app.lastSuccess?.isNotEmpty == true)
              WorkspaceNotice(message: app.lastSuccess!),
            WorkspacePanel(
              title: s.language,
              icon: Icons.translate_rounded,
              child: const Align(
                alignment: Alignment.centerLeft,
                child: LangToggle(),
              ),
            ),
            const SizedBox(height: 18),
            WorkspacePanel(
              title: s.lastReceipt,
              icon: Icons.receipt_long_outlined,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilledButton.tonalIcon(
                      onPressed: _showLastReceipt,
                      icon: const Icon(Icons.receipt_long_outlined, size: 18),
                      label: Text(s.lastReceipt),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: billCtrl,
                    decoration: InputDecoration(
                      labelText: s.reprintByBill,
                      prefixIcon: const Icon(Icons.tag_rounded),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        final sales =
                            await (app.db.select(app.db.sales)..where(
                                  (row) => row.billNumber.equals(
                                    billCtrl.text.trim(),
                                  ),
                                ))
                                .get();
                        if (sales.isEmpty) {
                          app.flashError(s.noBill);
                          return;
                        }
                        await app.receipts.previewPdf(
                          sales.first.id,
                          isSi: s.isSi,
                        );
                      },
                      icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                      label: Text(s.showPdfAgain),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            WorkspacePanel(
              title: app.isPracticeShop ? s.practiceShop : s.liveShop,
              icon: Icons.storefront_outlined,
              child: Text(
                app.isPracticeShop
                    ? (s.isSi
                          ? 'පුහුණු දත්ත සැබෑ වෙළඳසැල් වාර්තාවලින් වෙන්ව තබයි.'
                          : 'Practice data stays separate from real shop records.')
                    : (s.isSi
                          ? 'මෙය සැබෑ වෙළඳසැල් ප්‍රකාරයයි.'
                          : 'This device is using live shop records.'),
                style: const TextStyle(height: 1.5, color: AppTheme.muted),
              ),
            ),
            if (owner) ...[
              const SizedBox(height: 18),
              WorkspacePanel(
                title: s.ownerSetup,
                icon: Icons.admin_panel_settings_outlined,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      s.isSi
                          ? 'මුද්‍රණ යන්ත්‍රය සහ සම්බන්ධතාව හිමිකරු සැකසුම් යටතේය.'
                          : 'Printer and connection settings stay under owner setup.',
                      style: const TextStyle(
                        height: 1.5,
                        color: AppTheme.muted,
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: urlCtrl,
                      keyboardType: TextInputType.url,
                      decoration: InputDecoration(
                        labelText: 'API URL',
                        helperText: s.apiHelper,
                        prefixIcon: const Icon(Icons.link_rounded),
                      ),
                    ),
                    const SizedBox(height: 18),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: FilledButton.icon(
                        onPressed: () async {
                          await app.syncClient.setBaseUrl(urlCtrl.text.trim());
                          app.flashOk(s.urlSaved);
                        },
                        icon: const Icon(Icons.check_rounded, size: 18),
                        label: Text(s.saveUrl),
                      ),
                    ),
                    const SizedBox(height: 22),
                    TextField(
                      controller: printerCtrl,
                      decoration: InputDecoration(
                        labelText: s.printerAddress,
                        helperText: s.printerHelp,
                      ),
                    ),
                    const SizedBox(height: 18),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          app.printer = EscPosPrinterAdapter(
                            transport: 'bluetooth',
                            address: printerCtrl.text.trim(),
                          );
                          final ok = await app.printer.testPrint();
                          app.flashOk(
                            ok ? s.printerConfigured : s.printerEmpty,
                          );
                          if (!ok) app.printer = NullPrinterAdapter();
                        },
                        icon: const Icon(Icons.print_outlined, size: 18),
                        label: Text(s.printerTest),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
