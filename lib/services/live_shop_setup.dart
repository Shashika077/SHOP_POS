import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../core/colombo_time.dart';
import '../core/pin_hasher.dart';
import '../data/db/app_database.dart';

const _uuid = Uuid();

/// Empty real-shop setup (no demo catalogue). Call instead of seedDemoShop for live mode.
Future<void> seedEmptyLiveShop(
  AppDatabase db, {
  required String deviceId,
  required String platform,
  required String shopName,
  required String ownerPin,
}) async {
  final existing = await db.select(db.shops).get();
  if (existing.isNotEmpty) {
    throw StateError('Shop already configured');
  }
  final now = ColomboTime.now();
  final shopId = _uuid.v4();
  final salt = PinHasher.randomSalt();
  await db.into(db.shops).insert(ShopsCompanion.insert(
        id: shopId,
        name: shopName,
        nameSi: const Value('කූල්ස් ස්පොට්'),
        mode: 'live',
        activeDeviceId: Value(deviceId),
        createdAt: now,
      ));
  await db.into(db.devices).insert(DevicesCompanion.insert(
        id: deviceId,
        shopId: shopId,
        label: 'Counter 1',
        platform: platform,
        isActiveCounter: const Value(true),
        registeredAt: now,
      ));
  await db.into(db.users).insert(UsersCompanion.insert(
        id: _uuid.v4(),
        shopId: shopId,
        displayName: 'Owner',
        role: 'owner',
        pinSalt: salt,
        pinHash: PinHasher.hash(ownerPin, salt),
      ));
  await db.into(db.appMeta).insert(AppMetaCompanion.insert(key: 'device_id', value: deviceId));
  await db.into(db.appMeta).insert(AppMetaCompanion.insert(key: 'shop_id', value: shopId));
  await db.into(db.appMeta).insert(AppMetaCompanion.insert(key: 'sync_seq', value: '0'));
}
