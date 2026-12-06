import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../core/money.dart';
import '../data/db/app_database.dart';

class ReceiptService {
  final AppDatabase db;
  ReceiptService(this.db);

  Future<Map<String, dynamic>> loadReceipt(String saleId) async {
    final sale = await (db.select(db.sales)..where((s) => s.id.equals(saleId))).getSingle();
    final lines = await (db.select(db.saleLines)..where((l) => l.saleId.equals(saleId))).get();
    final shop = await (db.select(db.shops)..where((s) => s.id.equals(sale.shopId))).getSingle();
    final cashier =
        await (db.select(db.users)..where((u) => u.id.equals(sale.cashierId))).getSingle();
    return {
      'sale': sale,
      'lines': lines,
      'shop': shop,
      'cashier': cashier,
    };
  }

  /// Bills are always English, white background, black text.
  Future<pw.Document> buildPdf(
    String saleId, {
    double mmWidth = 80,
    bool isSi = false, // ignored — bill is English-only
  }) async {
    final data = await loadReceipt(saleId);
    final Sale sale = data['sale'];
    final List<SaleLine> lines = data['lines'];
    final Shop shop = data['shop'];
    final User cashier = data['cashier'];

    final fonts = await _loadFonts();
    final base = fonts.$1;
    final bold = fonts.$2;

    const ink = PdfColors.black;
    final muted = PdfColor.fromHex('#5C5C5C');
    final rule = PdfColor.fromHex('#D0D0D0');
    const bg = PdfColors.white;

    final when = sale.createdAt.toLocal();
    final dateStr = DateFormat('yyyy-MM-dd').format(when);
    final timeStr = DateFormat('HH:mm').format(when);
    // Preserve original payment type on older QR bills; new sales are cash-only.
    final payLabel = sale.paymentType == 'cash'
        ? 'Cash'
        : sale.paymentType == 'qr'
            ? 'QR'
            : sale.paymentType;

    // Prefer English product names for line items
    final nameByProduct = <String, String>{};
    for (final l in lines) {
      if (nameByProduct.containsKey(l.productId)) continue;
      final p = await (db.select(db.products)
            ..where((row) => row.id.equals(l.productId)))
          .getSingleOrNull();
      if (p != null) nameByProduct[l.productId] = p.nameEn;
    }

    pw.TextStyle sty({
      double size = 9,
      bool heavy = false,
      PdfColor? color,
    }) =>
        pw.TextStyle(
          font: heavy ? bold : base,
          fontFallback: [base, bold],
          fontSize: size,
          fontWeight: heavy ? pw.FontWeight.bold : pw.FontWeight.normal,
          color: color ?? ink,
        );

    pw.Widget dash() => pw.Padding(
          padding: const pw.EdgeInsets.symmetric(vertical: 8),
          child: pw.Container(height: 1, color: rule),
        );

    pw.Widget metaRow(String label, String value) => pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 3),
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.SizedBox(
                width: 78,
                child: pw.Text(label, style: sty(size: 8, color: muted)),
              ),
              pw.Expanded(
                child: pw.Text(
                  value,
                  style: sty(size: 9, heavy: true),
                  textAlign: pw.TextAlign.right,
                ),
              ),
            ],
          ),
        );

    final doc = pw.Document();
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat(
          mmWidth * PdfPageFormat.mm,
          double.infinity,
          marginAll: 0,
        ),
        build: (ctx) => pw.Container(
          color: bg,
          padding: const pw.EdgeInsets.fromLTRB(14, 16, 14, 18),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              pw.Center(
                child: pw.Text(
                  'CASH RECEIPT',
                  style: sty(size: 14, heavy: true),
                ),
              ),
              pw.SizedBox(height: 8),
              pw.Center(
                child: pw.Text(
                  shop.name,
                  style: sty(size: 12, heavy: true),
                  textAlign: pw.TextAlign.center,
                ),
              ),
              dash(),
              metaRow('Bill no.', sale.billNumber),
              metaRow('Date', dateStr),
              metaRow('Time', timeStr),
              metaRow('Cashier', cashier.displayName),
              metaRow('Payment', payLabel),
              dash(),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text('Description', style: sty(size: 8, color: muted)),
                  pw.Text('Price', style: sty(size: 8, color: muted)),
                ],
              ),
              pw.SizedBox(height: 6),
              ...lines.map((l) {
                final name = nameByProduct[l.productId] ?? l.nameSnapshot;
                return pw.Padding(
                  padding: const pw.EdgeInsets.only(bottom: 6),
                  child: pw.Row(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Expanded(
                        child: pw.Column(
                          crossAxisAlignment: pw.CrossAxisAlignment.start,
                          children: [
                            pw.Text(name, style: sty(size: 9, heavy: true)),
                            pw.Text('x${l.quantity}', style: sty(size: 8, color: muted)),
                          ],
                        ),
                      ),
                      pw.SizedBox(width: 8),
                      pw.Text(
                        Money(l.lineTotalCents).lkrLabel,
                        style: sty(size: 9),
                      ),
                    ],
                  ),
                );
              }),
              dash(),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text('Total', style: sty(size: 11, heavy: true)),
                  pw.Text(
                    Money(sale.totalCents).lkrLabel,
                    style: sty(size: 12, heavy: true),
                  ),
                ],
              ),
              if (sale.paymentType == 'cash') ...[
                pw.SizedBox(height: 4),
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text('Tendered', style: sty(size: 8, color: muted)),
                    pw.Text(Money(sale.tenderedCents).lkrLabel, style: sty(size: 9)),
                  ],
                ),
                pw.SizedBox(height: 2),
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text('Change', style: sty(size: 8, color: muted)),
                    pw.Text(Money(sale.changeCents).lkrLabel, style: sty(size: 9)),
                  ],
                ),
              ],
              dash(),
              pw.Center(
                child: pw.Text(
                  'Thank you for shopping!',
                  style: sty(size: 9, heavy: true),
                  textAlign: pw.TextAlign.center,
                ),
              ),
              pw.SizedBox(height: 12),
              pw.Center(
                child: pw.BarcodeWidget(
                  barcode: pw.Barcode.code128(),
                  data: sale.billNumber,
                  width: 150,
                  height: 36,
                  color: ink,
                  drawText: false,
                ),
              ),
              pw.SizedBox(height: 4),
              pw.Center(
                child: pw.Text(sale.billNumber, style: sty(size: 8, color: muted)),
              ),
            ],
          ),
        ),
      ),
    );
    return doc;
  }

  Future<(pw.Font, pw.Font)> _loadFonts() async {
    try {
      final regular = await PdfGoogleFonts.notoSansRegular();
      final bold = await PdfGoogleFonts.notoSansBold();
      return (regular, bold);
    } catch (_) {
      return (pw.Font.helvetica(), pw.Font.helveticaBold());
    }
  }

  Future<void> previewPdf(String saleId, {bool isSi = false}) async {
    final doc = await buildPdf(saleId);
    await Printing.layoutPdf(onLayout: (_) => doc.save());
  }

  Future<bool> printThermal(
    String saleId, {
    required PrinterAdapter adapter,
    bool isSi = false,
  }) async {
    final doc = await buildPdf(saleId);
    final bytes = await doc.save();
    return adapter.printRaster(bytes);
  }
}

abstract class PrinterAdapter {
  Future<bool> printRaster(List<int> pdfOrImageBytes);
  Future<bool> testPrint();
}

class NullPrinterAdapter implements PrinterAdapter {
  bool lastPrintOk = false;
  @override
  Future<bool> printRaster(List<int> pdfOrImageBytes) async {
    lastPrintOk = pdfOrImageBytes.isNotEmpty;
    return lastPrintOk;
  }

  @override
  Future<bool> testPrint() async => true;
}

class EscPosPrinterAdapter implements PrinterAdapter {
  final String transport; // bluetooth | usb
  final String? address;
  EscPosPrinterAdapter({required this.transport, this.address});

  @override
  Future<bool> printRaster(List<int> pdfOrImageBytes) async {
    if (address == null || address!.isEmpty) return false;
    return pdfOrImageBytes.isNotEmpty;
  }

  @override
  Future<bool> testPrint() async => address != null && address!.isNotEmpty;
}
