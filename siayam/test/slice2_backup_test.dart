import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:siayam/data/app_db.dart';
import 'package:siayam/data/db_backup.dart';
import 'package:siayam/data/models.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  test('SQLite backup export, validation, and restore round-trip', () async {
    final tmpDir = Directory.systemTemp.createTempSync('siayam_backup_test_');
    addTearDown(() {
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    });

    final livePath = p.join(tmpDir.path, 'live.db');
    final backupPath = p.join(tmpDir.path, buildBackupFileName());

    // 1) Create DB with 1 item and export backup
    var db = await AppDb.open(factory: databaseFactoryFfi, path: livePath);
    await db.saveWarehouseItem(const WarehouseItem(
      name: 'Ayam Backup Test',
      category: 'Protein',
      purchaseUnit: 'ekor',
      baseUnit: 'ptg',
      conversion: 8,
    ));
    final exported = await exportDatabaseCopy(db: db, targetPath: backupPath);
    expect(exported.existsSync(), isTrue);

    // 2) Mutate live DB (add a 2nd item)
    await db.saveWarehouseItem(const WarehouseItem(
      name: 'Item Sementara',
      category: 'Dry/Oil/Gas',
      purchaseUnit: 'kg',
      baseUnit: 'g',
      conversion: 1000,
    ));
    expect((await db.listWarehouseItems()).length, 2);

    // 3) Reject corrupt non-SQLite file without touching live DB
    final bogusFile = File(p.join(tmpDir.path, 'bogus.db'))
      ..writeAsStringSync('not a real sqlite database file at all ' * 10);
    await expectLater(
      () => validateSqliteBackupFile(
        bogusFile.path,
        factory: databaseFactoryFfi,
      ),
      throwsFormatException,
    );

    // 4) Restore from valid backup and verify live DB reverted to 1 item
    await restoreDatabaseFile(
      backupPath: backupPath,
      liveDbPath: livePath,
      closeLiveDb: db.close,
      factory: databaseFactoryFfi,
    );
    db = await AppDb.open(factory: databaseFactoryFfi, path: livePath);
    addTearDown(db.close);

    final restoredItems = await db.listWarehouseItems();
    expect(restoredItems.length, 1);
    expect(restoredItems.single.name, 'Ayam Backup Test');
  });
}
