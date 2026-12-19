import 'dart:io';

import 'package:excel/excel.dart';
import 'package:path/path.dart' as p;

import '../core/format.dart';
import 'app_db.dart';
import 'models.dart';

class ParsedExcelLedger {
  const ParsedExcelLedger({
    required this.defaultSourceName,
    required this.exportedAtMs,
    required this.entries,
  });

  final String defaultSourceName;
  final int? exportedAtMs;
  final List<LedgerEntry> entries;
}

String buildExcelFileName(String storeName, [DateTime? now]) {
  final d = now ?? DateTime.now();
  String p2(int n) => n < 10 ? '0$n' : '$n';
  final slug = storeName
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');
  final safeSlug = slug.isEmpty ? 'siayam' : slug;
  return 'siayam_ledger_${safeSlug}_${d.year}${p2(d.month)}${p2(d.day)}_${p2(d.hour)}${p2(d.minute)}.xlsx';
}

/// Exports this device's local ledger (Penjualan, Belanja/Waste, Biaya OPEX)
/// plus a readable Ringkasan sheet to a real `.xlsx` workbook.
Future<File> exportLedgerToExcel({
  required AppDb db,
  required String targetPath,
  int? startMs,
  int? endMs,
  int? nowMs,
}) async {
  final storeName = (await db.getSetting('store_name')) ?? 'SiAyam';
  final ts = nowMs ?? DateTime.now().millisecondsSinceEpoch;
  final entries = await db.loadLocalLedgerEntries(
    startMs: startMs,
    endMs: endMs,
  );
  final summary = LedgerSummary.fromEntries(
    sourceName: storeName,
    isLocal: true,
    entries: entries,
  );

  final excel = Excel.createExcel();
  excel.rename(excel.getDefaultSheet() ?? 'Sheet1', 'Ringkasan');

  // Sheet 1: Ringkasan (metadata + readable KPI totals)
  final sSummary = excel['Ringkasan'];
  sSummary.appendRow([TextCellValue('Kunci'), TextCellValue('Nilai')]);
  sSummary.appendRow([TextCellValue('source_name'), TextCellValue(storeName)]);
  sSummary.appendRow([TextCellValue('exported_at_ms'), IntCellValue(ts)]);
  sSummary.appendRow(
      [TextCellValue('exported_at'), TextCellValue(formatDateTime(ts))]);
  sSummary.appendRow([TextCellValue('format_version'), IntCellValue(1)]);
  sSummary.appendRow([TextCellValue(''), TextCellValue('')]);
  sSummary.appendRow([TextCellValue('Metrik'), TextCellValue('Nominal (Rp)')]);
  sSummary.appendRow([
    TextCellValue('Jumlah Transaksi Lunas'),
    IntCellValue(summary.saleCount),
  ]);
  sSummary.appendRow(
      [TextCellValue('Omzet Bersih'), IntCellValue(summary.netRevenue)]);
  sSummary.appendRow(
      [TextCellValue('Omzet Tunai'), IntCellValue(summary.cashRevenue)]);
  sSummary.appendRow(
      [TextCellValue('Omzet QRIS'), IntCellValue(summary.qrisRevenue)]);
  sSummary.appendRow(
      [TextCellValue('Total Diskon'), IntCellValue(summary.totalDiscount)]);
  sSummary.appendRow(
      [TextCellValue('Total HPP'), IntCellValue(summary.totalHpp)]);
  sSummary.appendRow(
      [TextCellValue('Gross Profit'), IntCellValue(summary.grossProfit)]);
  sSummary.appendRow(
      [TextCellValue('Belanja Gudang'), IntCellValue(summary.purchaseSpend)]);
  sSummary.appendRow(
      [TextCellValue('Biaya OPEX'), IntCellValue(summary.opexTotal)]);
  sSummary.appendRow(
      [TextCellValue('Waste / Rusak'), IntCellValue(summary.wasteCost)]);
  sSummary.appendRow(
      [TextCellValue('Net Cash Flow'), IntCellValue(summary.netCash)]);

  // Sheet 2: Penjualan (PAID orders)
  final sSales = excel['Penjualan'];
  sSales.appendRow([
    TextCellValue('paid_at_ms'),
    TextCellValue('tanggal'),
    TextCellValue('order_no'),
    TextCellValue('payment_method'),
    TextCellValue('discount'),
    TextCellValue('total_revenue'),
    TextCellValue('total_hpp'),
    TextCellValue('gross_profit'),
    TextCellValue('table_tag'),
  ]);
  for (final e in entries.where((e) => e.entryType == LedgerEntryType.sale)) {
    sSales.appendRow([
      IntCellValue(e.createdAt),
      TextCellValue(formatDateTime(e.createdAt)),
      TextCellValue(e.title),
      TextCellValue(e.paymentMethod?.db ?? ''),
      IntCellValue(e.discount),
      IntCellValue(e.revenue),
      IntCellValue(e.hpp),
      IntCellValue(e.revenue - e.hpp),
      TextCellValue(e.subtitle),
    ]);
  }

  // Sheet 3: Belanja & Waste
  final sStock = excel['Belanja'];
  sStock.appendRow([
    TextCellValue('created_at_ms'),
    TextCellValue('tanggal'),
    TextCellValue('type'),
    TextCellValue('item_name'),
    TextCellValue('total_cost'),
    TextCellValue('funding_source'),
    TextCellValue('detail'),
  ]);
  for (final e in entries.where((e) =>
      e.entryType == LedgerEntryType.purchase ||
      e.entryType == LedgerEntryType.waste)) {
    sStock.appendRow([
      IntCellValue(e.createdAt),
      TextCellValue(formatDateTime(e.createdAt)),
      TextCellValue(e.entryType.db),
      TextCellValue(e.title),
      IntCellValue(
          e.entryType == LedgerEntryType.purchase ? e.expense : e.waste),
      TextCellValue(e.fundingSource?.db ?? ''),
      TextCellValue(e.subtitle),
    ]);
  }

  // Sheet 4: Biaya OPEX
  final sOpex = excel['Biaya'];
  sOpex.appendRow([
    TextCellValue('created_at_ms'),
    TextCellValue('tanggal'),
    TextCellValue('category'),
    TextCellValue('amount'),
    TextCellValue('funding_source'),
    TextCellValue('note'),
  ]);
  for (final e in entries.where((e) => e.entryType == LedgerEntryType.opex)) {
    sOpex.appendRow([
      IntCellValue(e.createdAt),
      TextCellValue(formatDateTime(e.createdAt)),
      TextCellValue(e.title),
      IntCellValue(e.expense),
      TextCellValue(e.fundingSource?.db ?? FundingSource.kasOwner.db),
      TextCellValue(e.subtitle),
    ]);
  }

  final bytes = excel.save();
  if (bytes == null) {
    throw StateError('Gagal membuat file Excel');
  }
  final file = File(targetPath);
  file.parent.createSync(recursive: true);
  await file.writeAsBytes(bytes, flush: true);
  return file;
}

/// Parses a SiAyam `.xlsx` ledger workbook exported from another device.
ParsedExcelLedger parseLedgerFromExcel(String filePath) {
  final file = File(filePath);
  if (!file.existsSync()) {
    throw const FormatException('File Excel tidak ditemukan');
  }
  final bytes = file.readAsBytesSync();
  late final Excel excel;
  try {
    excel = Excel.decodeBytes(bytes);
  } catch (_) {
    throw const FormatException('File bukan dokumen Excel (.xlsx) yang valid');
  }

  final hasKnownSheet = excel.tables.keys.any(
    (k) => const {'Ringkasan', 'Penjualan', 'Belanja', 'Biaya'}.contains(k),
  );
  if (!hasKnownSheet) {
    throw const FormatException(
      'File Excel ini tidak memiliki sheet SiAyam (Ringkasan/Penjualan/Belanja/Biaya)',
    );
  }

  var sourceName = p.basenameWithoutExtension(filePath);
  int? exportedAtMs;

  final sSummary = excel.tables['Ringkasan'];
  if (sSummary != null) {
    for (var i = 1; i < sSummary.rows.length; i++) {
      final row = sSummary.rows[i];
      if (row.length < 2) continue;
      final key = _cellStr(row[0]).trim();
      if (key == 'source_name') {
        final v = _cellStr(row[1]).trim();
        if (v.isNotEmpty) sourceName = v;
      } else if (key == 'exported_at_ms') {
        exportedAtMs = _cellInt(row[1]);
      }
    }
  }

  final fallbackTs = exportedAtMs ?? DateTime.now().millisecondsSinceEpoch;
  final entries = <LedgerEntry>[];

  // Parse Penjualan
  final sSales = excel.tables['Penjualan'];
  if (sSales != null) {
    for (var i = 1; i < sSales.rows.length; i++) {
      final r = sSales.rows[i];
      if (r.length < 6) continue;
      final orderNo = _cellStr(r[2]).trim();
      final revenue = _cellInt(r[5]) ?? 0;
      if (orderNo.isEmpty && revenue == 0) continue;
      final ts = _cellInt(r[0]) ?? _parseDateTimeStr(_cellStr(r[1])) ?? fallbackTs;
      final payStr = _cellStr(r[3]).trim().toLowerCase();
      entries.add(LedgerEntry(
        sourceName: sourceName,
        isLocal: false,
        entryType: LedgerEntryType.sale,
        createdAt: ts,
        title: orderNo.isEmpty ? 'ORD-IMP-$i' : orderNo,
        subtitle: r.length > 8 ? _cellStr(r[8]).trim() : '',
        paymentMethod: PaymentMethod.fromDb(payStr),
        discount: _cellInt(r[4]) ?? 0,
        revenue: revenue,
        hpp: r.length > 6 ? (_cellInt(r[6]) ?? 0) : 0,
      ));
    }
  }

  // Parse Belanja & Waste
  final sStock = excel.tables['Belanja'];
  if (sStock != null) {
    for (var i = 1; i < sStock.rows.length; i++) {
      final r = sStock.rows[i];
      if (r.length < 5) continue;
      final itemName = _cellStr(r[3]).trim();
      final cost = _cellInt(r[4]) ?? 0;
      if (itemName.isEmpty && cost == 0) continue;
      final ts = _cellInt(r[0]) ?? _parseDateTimeStr(_cellStr(r[1])) ?? fallbackTs;
      final typeStr = _cellStr(r[2]).trim().toLowerCase();
      final isWaste = typeStr == 'waste';
      final srcStr = r.length > 5 ? _cellStr(r[5]).trim().toLowerCase() : '';
      entries.add(LedgerEntry(
        sourceName: sourceName,
        isLocal: false,
        entryType: isWaste ? LedgerEntryType.waste : LedgerEntryType.purchase,
        createdAt: ts,
        title: itemName.isEmpty ? 'Bahan Gudang' : itemName,
        subtitle: r.length > 6 ? _cellStr(r[6]).trim() : '',
        fundingSource: srcStr.isEmpty ? null : FundingSource.fromDb(srcStr),
        expense: isWaste ? 0 : cost,
        waste: isWaste ? cost : 0,
      ));
    }
  }

  // Parse Biaya OPEX
  final sOpex = excel.tables['Biaya'];
  if (sOpex != null) {
    for (var i = 1; i < sOpex.rows.length; i++) {
      final r = sOpex.rows[i];
      if (r.length < 4) continue;
      final category = _cellStr(r[2]).trim();
      final amount = _cellInt(r[3]) ?? 0;
      if (category.isEmpty && amount == 0) continue;
      final ts = _cellInt(r[0]) ?? _parseDateTimeStr(_cellStr(r[1])) ?? fallbackTs;
      final srcStr = r.length > 4 ? _cellStr(r[4]).trim().toLowerCase() : '';
      entries.add(LedgerEntry(
        sourceName: sourceName,
        isLocal: false,
        entryType: LedgerEntryType.opex,
        createdAt: ts,
        title: category.isEmpty ? 'Biaya OPEX' : category,
        subtitle: r.length > 5 ? _cellStr(r[5]).trim() : '',
        fundingSource:
            srcStr.isEmpty ? FundingSource.kasOwner : FundingSource.fromDb(srcStr),
        expense: amount,
      ));
    }
  }

  return ParsedExcelLedger(
    defaultSourceName: sourceName,
    exportedAtMs: exportedAtMs,
    entries: entries,
  );
}

String _cellStr(Data? cell) {
  final v = cell?.value;
  if (v == null) return '';
  return switch (v) {
    TextCellValue(:final value) => value.text ?? value.toString(),
    IntCellValue(:final value) => value.toString(),
    DoubleCellValue(:final value) =>
      value == value.roundToDouble() ? value.round().toString() : '$value',
    BoolCellValue(:final value) => value.toString(),
    _ => v.toString(),
  };
}

int? _cellInt(Data? cell) {
  final v = cell?.value;
  if (v == null) return null;
  return switch (v) {
    IntCellValue(:final value) => value,
    DoubleCellValue(:final value) => value.round(),
    TextCellValue() =>
      int.tryParse(_cellStr(cell).trim()) ??
          double.tryParse(_cellStr(cell).trim())?.round(),
    _ => int.tryParse(v.toString().trim()),
  };
}

int? _parseDateTimeStr(String raw) {
  final m = RegExp(r'^(\d{2})/(\d{2})/(\d{4})(?:\s+(\d{2}):(\d{2}))?$')
      .firstMatch(raw.trim());
  if (m == null) return null;
  return DateTime(
    int.parse(m.group(3)!),
    int.parse(m.group(2)!),
    int.parse(m.group(1)!),
    int.tryParse(m.group(4) ?? '0') ?? 0,
    int.tryParse(m.group(5) ?? '0') ?? 0,
  ).millisecondsSinceEpoch;
}
