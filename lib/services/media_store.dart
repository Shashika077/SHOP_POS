import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

/// Copies picked images into app documents so branding/photos work offline
/// and survive POS restarts.
class MediaStore {
  static const _uuid = Uuid();

  Future<Directory> _root() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'cools_spot_media'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<String> saveImage({
    required File source,
    required String kind, // shop_logo | product_photo
  }) async {
    final root = await _root();
    final ext = p.extension(source.path).toLowerCase();
    final safeExt =
        (ext == '.png' || ext == '.jpg' || ext == '.jpeg' || ext == '.webp')
            ? ext
            : '.jpg';
    final dest = File(p.join(root.path, '${kind}_${_uuid.v4()}$safeExt'));
    await source.copy(dest.path);
    return dest.path;
  }

  Future<void> deleteIfOwned(String? path) async {
    if (path == null || path.isEmpty) return;
    if (!path.contains('cools_spot_media')) return;
    final file = File(path);
    if (await file.exists()) {
      await file.delete();
    }
  }

  static bool fileExists(String? path) {
    if (path == null || path.isEmpty) return false;
    return File(path).existsSync();
  }
}
