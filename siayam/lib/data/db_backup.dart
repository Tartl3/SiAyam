import 'dart:io';

import 'package:sqflite/sqflite.dart';

import 'app_db.dart';

const List<int> _sqliteHeader = <int>[
  0x53, 0x51, 0x4c, 0x69, 0x74, 0x65, 0x20, 0x66, // "SQLite f"
  0x6f, 0x72, 0x6d, 0x61, 0x74, 0x20, 0x33, 0x00, // "ormat 3\0"
];

String buildBackupFileName([DateTime? now]) {
  final d = now ?? DateTime.now();
  String p2(int n) => n < 10 ? '0$n' : '$n';
  return 'siayam_backup_${d.year}${p2(d.month)}${p2(d.day)}_${p2(d.hour)}${p2(d.minute)}.db';
}

/// Validates that [filePath] is a real SQLite 3 file matching SiAyam's schema.
Future<void> validateSqliteBackupFile(
  String filePath, {
  DatabaseFactory? factory,
}) async {
  final file = File(filePath);
  if (!file.existsSync()) {
    throw const FormatException('File backup tidak ditemukan');
  }
  if (file.lengthSync() < 100) {
    throw const FormatException('File backup terlalu kecil / rusak');
  }

  final raf = file.openSync();
  late final List<int> header;
  try {
    header = raf.readSync(16);
  } finally {
    raf.closeSync();
  }
  for (var i = 0; i < 16; i++) {
    if (header[i] != _sqliteHeader[i]) {
      throw const FormatException('File bukan database SQLite yang valid');
    }
  }

  final dbFactory = factory ?? databaseFactory;
  Database? probe;
  try {
    probe = await dbFactory.openDatabase(
      filePath,
      options: OpenDatabaseOptions(readOnly: true),
    );
    final verRows = await probe.rawQuery('PRAGMA user_version');
    final version = (verRows.first.values.first as num).toInt();
    if (version < 1 || version > AppDb.schemaVersion) {
      throw FormatException(
        'Versi database tidak cocok (file v$version, app v${AppDb.schemaVersion})',
      );
    }
    final tables = await probe.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name IN ('warehouse_items', 'orders')",
    );
    if (tables.length < 2) {
      throw const FormatException(
        'File SQLite ini bukan database SiAyam',
      );
    }
  } finally {
    await probe?.close();
  }
}

/// Flushes WAL pages and copies the live SQLite DB to [targetPath].
Future<File> exportDatabaseCopy({
  required AppDb db,
  required String targetPath,
}) async {
  if (db.dbPath == inMemoryDatabasePath) {
    throw StateError('Database in-memory tidak dapat di-backup');
  }
  try {
    await db.raw.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
  } catch (_) {
    // Ignore if DB is not in WAL journal mode.
  }
  final target = File(targetPath);
  target.parent.createSync(recursive: true);
  return File(db.dbPath).copy(targetPath);
}

/// Validates [backupPath], closes the live DB, clears WAL/SHM sidecars,
/// and replaces [liveDbPath] atomically. Caller must reopen [AppDb] afterward.
Future<void> restoreDatabaseFile({
  required String backupPath,
  required String liveDbPath,
  required Future<void> Function() closeLiveDb,
  DatabaseFactory? factory,
}) async {
  await validateSqliteBackupFile(backupPath, factory: factory);
  await closeLiveDb();

  for (final suffix in const ['-wal', '-shm']) {
    final sidecar = File('$liveDbPath$suffix');
    if (sidecar.existsSync()) {
      sidecar.deleteSync();
    }
  }
  await File(backupPath).copy(liveDbPath);
}
