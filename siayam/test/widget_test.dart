import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:siayam/core/format.dart';
import 'package:siayam/data/app_db.dart';
import 'package:siayam/data/models.dart';
import 'package:siayam/ui/app_shell.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'test_fixtures.dart';

void main() {
  sqfliteFfiInit();

  testWidgets('First-time launch prompts Outlet vs Kitchen Center chooser',
      (tester) async {
    final db = await AppDb.open(
      factory: databaseFactoryFfiNoIsolate,
      path: inMemoryDatabasePath,
    );
    addTearDown(db.close);

    await tester.pumpWidget(SiAyamApp(db: db));
    await tester.pumpAndSettle();

    expect(find.text('Selamat Datang di SiAyam'), findsOneWidget);
    expect(find.text('Outlet'), findsOneWidget);
    expect(find.text('Kitchen Center'), findsOneWidget);

    await tester.tap(find.text('Outlet'));
    await tester.pumpAndSettle();

    expect(await db.getAppMode(), AppMode.outlet);
    expect(find.text('Belum ada menu POS'), findsOneWidget);
    expect(find.text('Stok'), findsOneWidget);
    expect(find.text('Gudang'), findsNothing);
    expect(find.text('Muat Data Contoh SiAyam'), findsNothing);
  });

  testWidgets(
      'Outlet flow: simple stock, simple menu, clean Kasir card, % discount, and Close Shift OPEX list',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final db = await AppDb.open(
      factory: databaseFactoryFfiNoIsolate,
      path: inMemoryDatabasePath,
    );
    addTearDown(db.close);

    await tester.pumpWidget(SiAyamApp(db: db));
    await tester.pumpAndSettle();

    // Pick Outlet mode on first launch
    await tester.tap(find.text('Outlet'));
    await tester.pumpAndSettle();

    // 1) Simplified Outlet Stock tab (no Prep L1, but includes Riwayat for transparency)
    await tester.tap(find.text('Stok'));
    await tester.pumpAndSettle();
    expect(find.text('Prep L1'), findsNothing);
    expect(find.text('Riwayat'), findsOneWidget);

    await tester.tap(find.text('+ Stok'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(
          TextField, 'Nama Item (Ayam Mentah, Box Sambal, dll)'),
      'Box Sambal',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Jumlah Stok'),
      '10',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Satuan (ekor/box/pcs)'),
      'box',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Harga / Satuan (Rp, opsional)'),
      '1000',
    );
    await tester.tap(find.text('Simpan'));
    await tester.pumpAndSettle();
    expect(find.text('Box Sambal'), findsOneWidget);
    expect(find.text('10 box'), findsOneWidget);
    expect(find.text('Rp 1.000/box'), findsOneWidget);

    // Quick +1 stock adjustment
    await tester.tap(find.byTooltip('Tambah 1'));
    await tester.pumpAndSettle();
    expect(find.text('11 box'), findsOneWidget);

    // Bulk update (+5) with purchase price via Update dialog (tracked in Rekap Belanja)
    await tester.tap(find.text('Update'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Jumlah Masuk (box)'),
      '5',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Total Harga Beli (Rp, opsional)'),
      '5000',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kas Owner'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Simpan'));
    await tester.pumpAndSettle();
    expect(find.text('16 box'), findsOneWidget);
    expect(find.text('Rp 1.000/box'), findsOneWidget);

    // 2) Add simple Menu with automatic stock decrement linked to Box Sambal
    await tester.tap(find.text('Menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('+ Menu'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Nama Menu (misal: Paket Original)'),
      'Ayam Geprek',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Harga Jual (Rp)'),
      '20000',
    );
    await tester.tap(find.text('+ Potong Stok'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Qty'), '2');
    await tester.tap(find.text('Simpan'));
    await tester.pumpAndSettle();
    expect(find.text('Ayam Geprek'), findsOneWidget);
    expect(find.text('Paket • Potong: Box Sambal 2 box'), findsOneWidget);

    // 3) Simplified Kasir card (category, name, price only — no HPP line) + % discount
    await tester.tap(find.text('Kasir'));
    await tester.pumpAndSettle();
    expect(find.text('Ayam Geprek'), findsOneWidget);
    expect(find.text('Rp 20.000'), findsOneWidget);
    expect(find.textContaining('HPP'), findsNothing);

    await tester.tap(find.text('Ayam Geprek'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Diskon (%)'), '25');
    await tester.pumpAndSettle();
    expect(find.text('Rp 15.000'), findsOneWidget);
    expect(find.text('DISKON 25% (-Rp 5.000)'), findsOneWidget);

    await tester.tap(find.text('Bayar'));
    await tester.pumpAndSettle();
    expect(find.text('Pilih Pembayaran'), findsOneWidget);
    expect(find.text('Tunai'), findsOneWidget);
    expect(find.text('QRIS'), findsOneWidget);
    await tester.tap(find.text('Tunai'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Konfirmasi Bayar'));
    await tester.pumpAndSettle();

    // Verify automatic stock decrement (16 box - 2 box = 14 box) and Outlet Stok Riwayat
    await tester.tap(find.text('Stok'));
    await tester.pumpAndSettle();
    expect(find.text('14 box'), findsOneWidget);
    expect(find.text('Grafik Harga Gudang'), findsNothing);

    await tester.tap(find.text('Riwayat'));
    await tester.pumpAndSettle();
    expect(find.textContaining('aktivitas • 1 belanja • Total Rp 5.000'),
        findsOneWidget);
    expect(find.text('Belanja stok outlet'), findsOneWidget);
    expect(find.text('Tambah cepat'), findsOneWidget);
    expect(find.text('Stok awal outlet'), findsOneWidget);

    // 4) Rekap: Operational removed; Tutup Kasir shows shift OPEX list + quick "+ OPEX"
    await tester.tap(find.text('Rekap'));
    await tester.pumpAndSettle();
    expect(find.text('+ Operasional'), findsNothing);
    expect(find.text('Biaya Operasional (Otomatis saat Tutup Kasir)'),
        findsNothing);

    await tester.tap(find.text('Tutup Kasir'));
    await tester.pumpAndSettle();
    expect(find.text('Daftar OPEX Shift (0)'), findsOneWidget);

    // Add OPEX right inside Close Shift dialog
    await tester.tap(find.text('+ OPEX'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Kategori (Listrik, Gas, Gaji, dll)'),
      'Es Batu',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Nominal (Rp)'),
      '5000',
    );
    await tester.tap(find.text('Simpan'));
    await tester.pumpAndSettle();

    // Close Shift dialog refreshes OPEX list and Estimasi Kas Laci (15k - 5k = 10k)
    expect(find.text('Daftar OPEX Shift (1 • Rp 5.000)'), findsOneWidget);
    expect(find.text('• Es Batu (Kas Kasir)'), findsOneWidget);
    expect(find.text('Estimasi Kas Laci: Rp 10.000'), findsOneWidget);

    await tester.tap(find.text('Tutup Shift'));
    await tester.pumpAndSettle();
    expect(find.text('Gudang Rp 5.000 • OPEX Rp 5.000'), findsOneWidget);
    expect(find.text('HPP Terpakai: Rp 2.000 • Waste: Rp 0'), findsOneWidget);

    // Verify OPEX Riwayat card on Rekap screen (Outlet mode)
    await tester.scrollUntilVisible(
      find.text('Riwayat Biaya OPEX'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('Riwayat Biaya OPEX'), findsOneWidget);
    expect(find.text('Es Batu'), findsOneWidget);
    expect(
      find.textContaining('1 catatan • Total Rp 5.000 • Kas Kasir Rp 5.000'),
      findsOneWidget,
    );
  });

  testWidgets('Kitchen Center POS checkout updates live Sales Recap on tablet layout',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final db = await AppDb.open(
      factory: databaseFactoryFfiNoIsolate,
      path: inMemoryDatabasePath,
    );
    addTearDown(db.close);
    await db.setAppMode(AppMode.kitchenCenter);
    await seedTestFixture(db);

    await tester.pumpWidget(SiAyamApp(db: db));
    await tester.pumpAndSettle();

    // Tap Paket Original in POS grid
    expect(find.text('Paket Original'), findsOneWidget);
    await tester.tap(find.text('Paket Original'));
    await tester.pumpAndSettle();

    // Checkout via Bayar -> Tunai -> Konfirmasi Bayar popup (blank cash = Pas)
    await tester.tap(find.text('Bayar'));
    await tester.pumpAndSettle();
    expect(find.text('Pilih Pembayaran'), findsOneWidget);
    await tester.tap(find.text('Tunai'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Konfirmasi Bayar'));
    await tester.pumpAndSettle();

    // Create an Open Bill and verify date is displayed + settle via Bayar -> QRIS popup
    await tester.tap(find.text('Paket Original'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(
        TextField,
        'Meja / Nama Tamu (opsional / untuk Open Bill)',
      ),
      'Meja 7',
    );
    await tester.tap(find.text('Bayar Nanti'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open Bill (1)'));
    await tester.pumpAndSettle();
    final todayDateStr = formatDate(DateTime.now().millisecondsSinceEpoch);
    expect(find.textContaining(todayDateStr), findsOneWidget);
    await tester.tap(find.text('Bayar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('QRIS'));
    await tester.pumpAndSettle();
    expect(find.text('Tidak ada Open Bill aktif saat ini.'), findsOneWidget);

    // Seed a past-day sale so Riwayat Rekap Harian shows multi-day history
    final twoDaysAgo = DateTime.now().subtract(const Duration(days: 2));
    final pastOrderMs = DateTime(
      twoDaysAgo.year,
      twoDaysAgo.month,
      twoDaysAgo.day,
      13,
      30,
    ).millisecondsSinceEpoch;
    final paketMenu =
        (await db.listMenuItems()).firstWhere((m) => m.name == 'Paket Original');
    await db.createOrder(
      defaultMode: OrderMode.dineIn,
      lines: [
        CartLineInput(
          menuItemId: paketMenu.id!,
          qty: 3,
          orderMode: OrderMode.dineIn,
        ),
      ],
      paymentMethod: PaymentMethod.qris,
      nowMs: pastOrderMs,
    );

    // Switch to Rekap tab in NavigationRail
    await tester.tap(find.text('Rekap'));
    await tester.pumpAndSettle();

    // Add OPEX via UI in Kitchen Center mode
    await tester.tap(find.text('+ Biaya OPEX'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Kategori (Listrik, Gas, Gaji, dll)'),
      'Gas Dapur',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Nominal (Rp)'),
      '25000',
    );
    await tester.tap(find.text('Kas Owner').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Catatan (opsional)'),
      'Tabung 3kg',
    );
    await tester.tap(find.text('Simpan'));
    await tester.pumpAndSettle();

    // Verify Omzet Bersih Rp 30.000 (15k Tunai + 15k QRIS), Kemarin range, and OPEX Riwayat
    expect(find.text('Rp 30.000'), findsWidgets);
    expect(find.text('Kemarin'), findsWidgets);
    expect(find.text('Grafik Tren Penjualan'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('2 porsi (100%)'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('2 porsi (100%)'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Riwayat Rekap Harian'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('Riwayat Rekap Harian'), findsOneWidget);
    expect(find.textContaining('2 hari • Total Omzet Rp 75.000'), findsOneWidget);
    final pastDateStr = formatDate(pastOrderMs);
    expect(find.textContaining(pastDateStr), findsOneWidget);

    // Tap past day row to inspect full daily recap detail dialog
    await tester.tap(find.textContaining(pastDateStr));
    await tester.pumpAndSettle();
    expect(find.textContaining('Rekap Harian —'), findsOneWidget);
    expect(find.text('3x Paket Original'), findsOneWidget);
    await tester.tap(find.text('Tutup'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Riwayat Biaya OPEX'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('Riwayat Biaya OPEX'), findsOneWidget);
    expect(find.text('Gas Dapur'), findsOneWidget);
    expect(find.textContaining('Kas Owner Rp 25.000'), findsOneWidget);

    // Switch to Gudang tab and verify Pusat price graphic + L0, L1, L2, and Pengaturan
    await tester.tap(find.text('Gudang'));
    await tester.pumpAndSettle();
    expect(find.text('Grafik Harga Gudang'), findsOneWidget);
    expect(find.text('Beras'), findsWidgets);
    await tester.tap(find.text('Protein'));
    await tester.pumpAndSettle();
    expect(find.text('Ayam Marinasi'), findsOneWidget);

    await tester.tap(find.text('Prep L1'));
    await tester.pumpAndSettle();
    expect(find.text('Ayam Goreng Tepung'), findsOneWidget);

    await tester.tap(find.text('Menu L2'));
    await tester.pumpAndSettle();
    expect(find.text('Paket Original (Paket)'), findsOneWidget);

    await tester.tap(find.text('Riwayat'));
    await tester.pumpAndSettle();
    expect(find.textContaining('belanja • Total'), findsOneWidget);
    expect(find.text('Beras'), findsWidgets);
    expect(find.text('Penjualan'), findsWidgets);

    await tester.tap(find.text('Pengaturan'));
    await tester.pumpAndSettle();
    expect(find.text('Backup Database (.db)'), findsOneWidget);

    // Seed an imported device ledger and verify Gabungan tab sums local + imported
    await db.replaceImportedSource(
      sourceName: 'Cabang B',
      entries: [
        LedgerEntry(
          sourceName: 'Cabang B',
          isLocal: false,
          entryType: LedgerEntryType.sale,
          createdAt: DateTime.now().millisecondsSinceEpoch,
          title: 'ORD-B001',
          paymentMethod: PaymentMethod.qris,
          revenue: 25000,
          hpp: 10000,
        ),
      ],
    );
    await tester.tap(find.text('Gabungan'));
    await tester.pumpAndSettle();
    expect(find.text('Total Gabungan (Semua Ledger)'), findsOneWidget);
    expect(find.text('Cabang B'), findsWidgets);
    // Combined Omzet: 30.000 (today) + 45.000 (2 days ago) + 25.000 (Cabang B) = Rp 100.000
    expect(find.text('Rp 100.000'), findsWidgets);
  });

  testWidgets('Phone layout has zero overflow when soft keyboard opens',
      (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetViewInsets);

    final db = await AppDb.open(
      factory: databaseFactoryFfiNoIsolate,
      path: inMemoryDatabasePath,
    );
    addTearDown(db.close);
    await db.setAppMode(AppMode.kitchenCenter);
    await seedTestFixture(db);

    await tester.pumpWidget(SiAyamApp(db: db));
    await tester.pumpAndSettle();

    // Add an item and open mobile cart view
    await tester.scrollUntilVisible(
      find.text('Paket Original'),
      150,
      scrollable: find.descendant(
        of: find.byType(GridView),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(find.text('Paket Original'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bayar (1)'));
    await tester.pumpAndSettle();

    // Simulate soft keyboard animating up to 320px
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    await tester.pumpAndSettle();

    // Type discount (%) and verify total updates live without rebuilding errors
    await tester.enterText(
      find.widgetWithText(TextField, 'Diskon (%)'),
      '20',
    );
    await tester.pumpAndSettle();
    expect(find.text('Rp 12.000'), findsOneWidget);

    // Switch to Gudang tab, check Pusat chart on phone, then open Purchase dialog with keyboard up
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    await tester.tap(find.text('Gudang'));
    await tester.pumpAndSettle();
    expect(find.text('Grafik Harga Gudang'), findsOneWidget);

    await tester.drag(
      find.byType(ListView).first,
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Belanja').first);
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    await tester.pumpAndSettle();

    // Close dialog, test Gudang L1, L2 + L2 editor, Riwayat, and Pengaturan on phone
    await tester.tap(find.text('Batal'));
    await tester.pumpAndSettle();
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();

    await tester.tap(find.text('L1'));
    await tester.pumpAndSettle();
    expect(find.text('Ayam Goreng Tepung'), findsOneWidget);

    await tester.tap(find.text('L2'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Edit Menu').first);
    await tester.pumpAndSettle();
    expect(find.text('Edit Menu POS'), findsOneWidget);
    await tester.tap(find.text('Batal'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Riwayat'));
    await tester.pumpAndSettle();
    expect(find.textContaining('belanja • Total'), findsOneWidget);

    await tester.tap(find.text('Atur'));
    await tester.pumpAndSettle();
    expect(find.text('Backup Database (.db)'), findsOneWidget);

    // Switch to Rekap, open Tutup Kasir dialog with keyboard up, then verify line graph
    await tester.tap(find.text('Rekap'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tutup Kasir'));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Batal'));
    await tester.pumpAndSettle();
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Grafik Tren Penjualan'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('Grafik Tren Penjualan'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Riwayat Rekap Harian'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('Riwayat Rekap Harian'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Riwayat Biaya OPEX'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('Riwayat Biaya OPEX'), findsOneWidget);

    // Switch to Gabungan tab on phone and verify zero overflow
    await tester.tap(find.text('Gabungan'));
    await tester.pumpAndSettle();
    expect(find.text('Total Gabungan (Semua Ledger)'), findsOneWidget);
    expect(find.text('Export Excel'), findsOneWidget);
    expect(find.text('Import Excel'), findsOneWidget);
  });
}
