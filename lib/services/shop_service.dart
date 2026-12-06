import 'dart:io';

import 'package:drift/drift.dart';

import '../data/db/app_database.dart';
import 'auth_service.dart';
import 'media_store.dart';
import 'sync_queue.dart';

class ShopService {
  final AppDatabase db;
  final SyncQueue sync;
  final MediaStore media;
  ShopService(this.db, this.sync, [MediaStore? mediaStore])
      : media = mediaStore ?? MediaStore();

  Future<Shop> getShop(String shopId) {
    return (db.select(db.shops)..where((s) => s.id.equals(shopId))).getSingle();
  }

  /// Renames the shop and optionally updates the logo. Preserves shop id so
  /// sales, stock, and users stay linked.
  Future<Shop> updateDetails({
    required AuthSession session,
    required String name,
    required String nameSi,
    String? logoSourcePath,
    bool clearLogo = false,
  }) async {
    AuthService(db).requireOwner(session);
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw AuthException('වෙළඳසැල් නම අවශ්‍යයි', 'Shop name is required');
    }
    final si = nameSi.trim().isEmpty ? trimmed : nameSi.trim();
    final current = await getShop(session.shop.id);
    String? nextLogo = current.logoPath;
    if (clearLogo) {
      await media.deleteIfOwned(current.logoPath);
      nextLogo = null;
    } else if (logoSourcePath != null && logoSourcePath != current.logoPath) {
      final saved =
          await media.saveImage(source: File(logoSourcePath), kind: 'shop_logo');
      await media.deleteIfOwned(current.logoPath);
      nextLogo = saved;
    }

    await (db.update(db.shops)..where((s) => s.id.equals(session.shop.id))).write(
      ShopsCompanion(
        name: Value(trimmed),
        nameSi: Value(si),
        logoPath: Value(nextLogo),
      ),
    );
    await sync.enqueueInTransaction(
      shopId: session.shop.id,
      deviceId: session.device.id,
      eventType: 'shop_update',
      payload: {
        'shopId': session.shop.id,
        'name': trimmed,
        'nameSi': si,
        'hasLogo': nextLogo != null,
      },
    );
    return getShop(session.shop.id);
  }
}
