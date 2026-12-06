/// Keep codes as text including leading zeros; normalize equivalent UPC/EAN.
class BarcodeUtil {
  static String normalize(String raw) {
    var code = raw.trim();
    if (code.isEmpty) return code;

    // Strip quiet-zone whitespace / BOM only — preserve leading zeros.
    code = code.replaceAll(RegExp(r'[\u200B-\u200D\uFEFF]'), '');

    // UPC-A (12) ↔ EAN-13 with leading zero
    if (RegExp(r'^\d{12}$').hasMatch(code)) {
      return '0$code';
    }
    if (RegExp(r'^0\d{12}$').hasMatch(code)) {
      return code;
    }
    // EAN-8 / EAN-13 / Code128 / QR payload — keep as-is
    return code;
  }

  static bool looksLikeProductCode(String raw) {
    final code = normalize(raw);
    if (code.isEmpty) return false;
    // Payment QR payloads are typically URLs or long opaque strings with schemes.
    final lower = code.toLowerCase();
    if (lower.startsWith('http://') ||
        lower.startsWith('https://') ||
        lower.startsWith('upi://') ||
        lower.contains('lankaqr') ||
        lower.startsWith('000201')) {
      return false; // treat as payment QR candidate
    }
    return true;
  }

  static bool isPaymentQr(String raw) => !looksLikeProductCode(raw);
}
