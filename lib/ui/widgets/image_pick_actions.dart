import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../app_state.dart';
import '../theme/app_theme.dart';

/// Picks an image for shop logo or product photo.
/// Android: Take a photo / Choose from gallery.
/// Windows (and desktop): Choose image.
Future<String?> pickShopOrProductImage(BuildContext context) async {
  final s = context.read<AppState>().s;
  final picker = ImagePicker();

  Future<String?> from(ImageSource source) async {
    final file = await picker.pickImage(
      source: source,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 88,
    );
    return file?.path;
  }

  final isAndroid = !kIsWeb && Platform.isAndroid;
  if (!isAndroid) {
    return from(ImageSource.gallery);
  }

  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              s.addPhotoOptional,
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
            ),
            const SizedBox(height: 12),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined, color: AppTheme.berry),
              title: Text(s.takePhoto),
              onTap: () async {
                final path = await from(ImageSource.camera);
                if (ctx.mounted) Navigator.pop(ctx, path);
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined, color: AppTheme.mint),
              title: Text(s.chooseFromGallery),
              onTap: () async {
                final path = await from(ImageSource.gallery);
                if (ctx.mounted) Navigator.pop(ctx, path);
              },
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(s.cancel),
            ),
          ],
        ),
      ),
    ),
  );
}

class LocalImagePreview extends StatelessWidget {
  final String? path;
  final double height;
  final Widget fallback;
  const LocalImagePreview({
    super.key,
    required this.path,
    required this.fallback,
    this.height = 140,
  });

  @override
  Widget build(BuildContext context) {
    if (path == null || path!.isEmpty || !File(path!).existsSync()) {
      return SizedBox(height: height, child: fallback);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Image.file(
        File(path!),
        height: height,
        width: double.infinity,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => SizedBox(height: height, child: fallback),
      ),
    );
  }
}
