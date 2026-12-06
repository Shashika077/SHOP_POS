import 'package:flutter/material.dart';
import 'package:flutter_zxing/scanner.dart';

import '../theme/app_theme.dart';

/// Full-screen-ish webcam barcode / QR scanner sheet for Windows + Android.
Future<String?> showWebcamBarcodeSheet(
  BuildContext context, {
  required String title,
  required String hint,
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.black,
    builder: (_) => _WebcamBarcodeSheet(title: title, hint: hint),
  );
}

class _WebcamBarcodeSheet extends StatefulWidget {
  final String title;
  final String hint;
  const _WebcamBarcodeSheet({required this.title, required this.hint});

  @override
  State<_WebcamBarcodeSheet> createState() => _WebcamBarcodeSheetState();
}

class _WebcamBarcodeSheetState extends State<_WebcamBarcodeSheet> {
  String? _last;
  bool _done = false;

  void _onCode(String code) {
    if (_done) return;
    final trimmed = code.trim();
    if (trimmed.isEmpty || trimmed == _last) return;
    _last = trimmed;
    _done = true;
    Navigator.pop(context, trimmed);
  }

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height * 0.88;
    return SizedBox(
      height: height,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
            child: Row(
              children: [
                const Icon(Icons.videocam_outlined, color: Colors.white70),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.title,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          fontSize: 16,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        widget.hint,
                        style: const TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded, color: Colors.white),
                ),
              ],
            ),
          ),
          Expanded(
            child: ClipRRect(
              borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  BarcodeScanner(
                    template: const ScannerTemplate.minimal(),
                    onDetect: (capture) {
                      final code = capture.barcode.text;
                      if (code.isNotEmpty) _onCode(code);
                    },
                  ),
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: Container(
                      width: double.infinity,
                      margin: const EdgeInsets.all(16),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppTheme.berry.withValues(alpha: 0.5)),
                      ),
                      child: const Text(
                        'Hold a barcode or QR in front of the webcam',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
