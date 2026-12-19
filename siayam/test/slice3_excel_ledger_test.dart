import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:siayam/data/app_db.dart';
import 'package:siayam/data/excel_sync.dart';
import 'package:siayam/data/models.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  Future<AppDb> openTestDb(String path) => AppDb.open(
        factory: databaseFactoryFfi,
        path: path,
      );

  test('Excel export/import round-trip sums local + imported device ledgers',
      () async {
    final tmpDir = Directory.systemTemp.createTempSync('siayam_excel_test_');
    addTearDown(() {
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    });

    // ── Device B: create sales, purchase, waste, and OPEX, then export .xlsx ──
    final dbB = await openTestDb(p.join(tmpDir.path, 'device_b.db'));
    addTearDown(dbB.close);
    await dbB.setSetting('store_name', 'SiAyam Cabang B');

    final ayamB = await dbB.saveWarehouseItem(const WarehouseItem(
      name: 'Ayam Potong',
      category: 'Protein',
      purchaseUnit: 'ekor',
      baseUnit: 'ptg',
      conversion: 8,
    ));
    await dbB.recordPurchase(
      l0Id: ayamB,
      purchaseQty: 1,
      totalCost: 40000, // 8 ptg @ Rp 5.000
      fundingSource: FundingSource.kasKasir,
      note: 'Pasar B',
      nowMs: 1000,
    );
    final menuB = await dbB.saveMenuItem(MenuItem(
      name: 'Ayam Goreng',
      category: 'Satuan',
      price: 15000,
      components: [MenuComponent(refType: RefType.l0, refId: ayamB, qty: 1)],
    ));
    await dbB.createOrder(
      defaultMode: OrderMode.dineIn,
      paymentMethod: PaymentMethod.qris,
      lines: [
        CartLineInput(menuItemId: menuB, qty: 2, orderMode: OrderMode.dineIn),
      ], // Revenue 30k, HPP 10k, Profit 20k
      nowMs: 2000,
    );
    await dbB.recordWaste(
      refType: RefType.l0,
      refId: ayamB,
      qty: 1, // Waste 5k
      note: 'Gosong',
      nowMs: 2500,
    );
    await dbB.recordExpense(
      category: 'Gas',
      amount: 22000,
      fundingSource: FundingSource.kasOwner,
      note: 'Tabung 3kg',
      nowMs: 3000,
    );

    final xlsxPath = p.join(tmpDir.path, buildExcelFileName('SiAyam Cabang B'));
    final exported = await exportLedgerToExcel(
      db: dbB,
      targetPath: xlsxPath,
      nowMs: 4000,
    );
    expect(exported.existsSync(), isTrue);

    // Reject bogus non-xlsx file
    final bogus = File(p.join(tmpDir.path, 'bad.xlsx'))
      ..writeAsStringSync('not an excel file');
    expect(() => parseLedgerFromExcel(bogus.path), throwsFormatException);

    // Parse exported workbook
    final parsed = parseLedgerFromExcel(exported.path);
    expect(parsed.defaultSourceName, 'SiAyam Cabang B');
    expect(parsed.entries.length, 4); // 1 sale + 1 purchase + 1 waste + 1 opex

    // ── Device A: has its own local transactions, then imports Device B ──
    final dbA = await openTestDb(p.join(tmpDir.path, 'device_a.db'));
    addTearDown(dbA.close);
    await dbA.setSetting('store_name', 'SiAyam Pusat');

    final menuA = await dbA.saveMenuItem(const MenuItem(
      name: 'Paket Pusat',
      category: 'Paket',
      price: 25000,
      components: [],
    ));
    await dbA.createOrder(
      defaultMode: OrderMode.dineIn,
      paymentMethod: PaymentMethod.cash,
      cashReceived: 50000,
      lines: [
        CartLineInput(menuItemId: menuA, qty: 2, orderMode: OrderMode.dineIn),
      ], // Revenue 50k, HPP 0
      nowMs: 3500,
    );
    await dbA.recordExpense(
      category: 'Listrik',
      amount: 10000,
      fundingSource: FundingSource.kasKasir,
      nowMs: 3600,
    );

    await dbA.replaceImportedSource(
      sourceName: parsed.defaultSourceName,
      entries: parsed.entries,
      nowMs: 5000,
    );
    // Re-importing same source must replace cleanly without double-counting
    await dbA.replaceImportedSource(
      sourceName: parsed.defaultSourceName,
      entries: parsed.entries,
      nowMs: 6000,
    );

    final combined = await dbA.loadCombinedLedger();
    // Local Device A
    expect(combined.localSummary.sourceName, 'SiAyam Pusat');
    expect(combined.localSummary.netRevenue, 50000);
    expect(combined.localSummary.cashRevenue, 50000);
    expect(combined.localSummary.opexTotal, 10000);

    // Imported Device B
    expect(combined.importedSummaries.length, 1);
    final impB = combined.importedSummaries.single;
    expect(impB.sourceName, 'SiAyam Cabang B');
    expect(impB.netRevenue, 30000);
    expect(impB.qrisRevenue, 30000);
    expect(impB.totalHpp, 10000);
    expect(impB.grossProfit, 20000);
    expect(impB.purchaseSpend, 40000);
    expect(impB.opexTotal, 22000);
    expect(impB.wasteCost, 5000);

    // Combined Sum (Device A + Device B)
    final total = combined.totalSummary;
    expect(total.saleCount, 2);
    expect(total.netRevenue, 80000); // 50k + 30k
    expect(total.cashRevenue, 50000);
    expect(total.qrisRevenue, 30000);
    expect(total.totalHpp, 10000);
    expect(total.grossProfit, 70000); // 50k + 20k
    expect(total.purchaseSpend, 40000);
    expect(total.opexTotal, 32000); // 10k + 22k
    expect(total.wasteCost, 5000);
    expect(total.netCash, 8000); // 80k - 40k - 32k
    expect(combined.entries.length, 6); // 2 local + 4 imported

    // Deleting imported source preserves local data
    await dbA.deleteImportedSource('SiAyam Cabang B');
    final afterDelete = await dbA.loadCombinedLedger();
    expect(afterDelete.importedSummaries, isEmpty);
    expect(afterDelete.totalSummary.netRevenue, 50000);
  });
}
