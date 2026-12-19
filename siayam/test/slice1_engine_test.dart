import 'package:flutter_test/flutter_test.dart';
import 'package:siayam/core/format.dart';
import 'package:siayam/core/receipt_text.dart';
import 'package:siayam/data/app_db.dart';
import 'package:siayam/data/models.dart';
import 'package:siayam/ui/recap_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'test_fixtures.dart';

void main() {
  sqfliteFfiInit();

  Future<AppDb> openTestDb() => AppDb.open(
        factory: databaseFactoryFfi,
        path: inMemoryDatabasePath,
      );

  group('Formatting helpers', () {
    test('formatRp handles zero, thousands, and negatives', () {
      expect(formatRp(0), 'Rp 0');
      expect(formatRp(15000), 'Rp 15.000');
      expect(formatRp(1250000), 'Rp 1.250.000');
      expect(formatRp(-5500), '-Rp 5.500');
    });

    test('formatQty strips trailing zeros', () {
      expect(formatQty(10.0), '10');
      expect(formatQty(1.50), '1.5');
      expect(formatQty(2.25), '2.25');
    });

    test('formatCompactRp shortens thousands and millions', () {
      expect(formatCompactRp(0), '0');
      expect(formatCompactRp(15000), '15rb');
      expect(formatCompactRp(1250000), '1.3jt');
      expect(formatCompactRp(-2000000), '-2jt');
    });
  });

  group('WAC & Costing math', () {
    test('shrinkage yield and safe WAC merge including negative stock', () async {
      final db = await openTestDb();
      addTearDown(db.close);

      final chiliId = await db.saveWarehouseItem(const WarehouseItem(
        name: 'Cabai Merah',
        category: 'Produce/Bumbu',
        purchaseUnit: 'kg',
        baseUnit: 'g',
        conversion: 1000,
        yieldPct: 80, // 1 kg -> 800g usable
      ));

      // Purchase 1: 1 kg @ Rp 40.000 => 800g usable => Rp 50/g
      await db.recordPurchase(
        l0Id: chiliId,
        purchaseQty: 1,
        totalCost: 40000,
        fundingSource: FundingSource.kasOwner,
        nowMs: 1000,
      );
      var item = (await db.listWarehouseItems()).single;
      expect(item.stockBase, closeTo(800, 0.001));
      expect(item.wacBaseCost, closeTo(50.0, 0.001));

      // Purchase 2: 1 kg @ Rp 80.000 => +800g usable => (40k + 80k) / 1600g = Rp 75/g
      await db.recordPurchase(
        l0Id: chiliId,
        purchaseQty: 1,
        totalCost: 80000,
        fundingSource: FundingSource.kasOwner,
        nowMs: 2000,
      );
      item = (await db.listWarehouseItems()).single;
      expect(item.stockBase, closeTo(1600, 0.001));
      expect(item.wacBaseCost, closeTo(75.0, 0.001));

      // Simulate negative stock via opname (-200g) then purchase 1 kg @ Rp 64.000
      // Safe WAC must reset directly to 64.000 / 800g = Rp 80/g (no negative distortion)
      await db.recordOpname(
        refType: RefType.l0,
        refId: chiliId,
        actualStock: -200,
        nowMs: 3000,
      );
      await db.recordPurchase(
        l0Id: chiliId,
        purchaseQty: 1,
        totalCost: 64000,
        fundingSource: FundingSource.kasOwner,
        nowMs: 4000,
      );
      item = (await db.listWarehouseItems()).single;
      expect(item.stockBase, closeTo(600, 0.001));
      expect(item.wacBaseCost, closeTo(80.0, 0.001));

      final history = await db.listPurchaseHistory(chiliId);
      expect(history.length, 3);
      expect(history.first.unitCost, closeTo(80.0, 0.001));
    });
  });

  group('L1 auto-explode vs batch tracking & Dine-In vs Takeaway', () {
    test('deducts L1 prepStock, explodes virtual L1 to L0, toggles packaging',
        () async {
      final db = await openTestDb();
      addTearDown(db.close);

      await seedTestFixture(db, nowMs: 1000);

      final l0Before = {
        for (final i in await db.listWarehouseItems()) i.name: i
      };
      final l1Before = {for (final r in await db.listSubRecipes()) r.name: r};
      final menus = {for (final m in await db.listMenuItems()) m.name: m};
      final paketOri = menus['Paket Original']!;

      // Sell 1 Dine-In + 1 Takeaway of Paket Original in a single mixed order
      final order = await db.createOrder(
        defaultMode: OrderMode.dineIn,
        paymentMethod: PaymentMethod.cash,
        cashReceived: 50000,
        lines: [
          CartLineInput(
            menuItemId: paketOri.id!,
            qty: 1,
            orderMode: OrderMode.dineIn,
          ),
          CartLineInput(
            menuItemId: paketOri.id!,
            qty: 1,
            orderMode: OrderMode.takeaway,
            note: 'bungkus',
          ),
        ],
        nowMs: 2000,
      );

      expect(order.totalRevenue, 30000);
      expect(order.cashChange, 20000);

      final l0After = {
        for (final i in await db.listWarehouseItems()) i.name: i
      };
      final l1After = {for (final r in await db.listSubRecipes()) r.name: r};

      // Batch-tracked L1s deducted by 2 portions
      expect(
        l1After['Ayam Goreng Tepung']!.prepStock,
        closeTo(l1Before['Ayam Goreng Tepung']!.prepStock - 2, 0.001),
      );
      expect(
        l1After['Sambal Merah']!.prepStock,
        closeTo(l1Before['Sambal Merah']!.prepStock - 2, 0.001),
      );

      // Virtual L1 (Nasi Putih, 800g / 10 porsi = 80g per porsi) auto-exploded to L0 Beras (-160g)
      expect(l1After['Nasi Putih']!.prepStock, 0);
      expect(
        l0After['Beras']!.stockBase,
        closeTo(l0Before['Beras']!.stockBase - 160, 0.001),
      );

      // Takeaway-only packaging deducted by 1 (only for the Takeaway line!)
      expect(
        l0After['Styrofoam Box']!.stockBase,
        closeTo(l0Before['Styrofoam Box']!.stockBase - 1, 0.001),
      );
      expect(
        l0After['Kantong Plastik']!.stockBase,
        closeTo(l0Before['Kantong Plastik']!.stockBase - 1, 0.001),
      );
    });

    test('non-blocking sale allows prepStock to go negative cleanly', () async {
      final db = await openTestDb();
      addTearDown(db.close);

      final ayamId = await db.saveWarehouseItem(const WarehouseItem(
        name: 'Ayam',
        category: 'Protein',
        purchaseUnit: 'ekor',
        baseUnit: 'ptg',
        conversion: 8,
        wacBaseCost: 4500,
        stockBase: 8,
      ));
      final l1Id = await db.saveSubRecipe(SubRecipe(
        name: 'Ayam Goreng',
        outputUnit: 'ptg',
        yieldQty: 8,
        trackPrepStock: true,
        prepStock: 0,
        ingredients: [RecipeIngredient(l0Id: ayamId, qtyBase: 8)],
      ));
      final menuId = await db.saveMenuItem(MenuItem(
        name: 'Ayam Satuan',
        category: 'Satuan',
        price: 10000,
        components: [MenuComponent(refType: RefType.l1, refId: l1Id, qty: 1)],
      ));

      final order = await db.createOrder(
        defaultMode: OrderMode.dineIn,
        paymentMethod: PaymentMethod.qris,
        lines: [
          CartLineInput(
            menuItemId: menuId,
            qty: 3,
            orderMode: OrderMode.dineIn,
          ),
        ],
        nowMs: 1000,
      );

      expect(order.totalHpp, 13500); // fallback to theoretical 4500 * 3
      final l1 = (await db.listSubRecipes()).single;
      expect(l1.prepStock, closeTo(-3, 0.001));
    });
  });

  group('Open Bills, - Item, Void & Recipe-Edit Immunity', () {
    test('cancelOpenOrderItem + voidOrder never double-restores stock',
        () async {
      final db = await openTestDb();
      addTearDown(db.close);
      await seedTestFixture(db, nowMs: 1000);

      final l0Start = {
        for (final i in await db.listWarehouseItems()) i.name: i.stockBase
      };
      final l1Start = {
        for (final r in await db.listSubRecipes()) r.name: r.prepStock
      };
      final menus = {for (final m in await db.listMenuItems()) m.name: m};
      final paketOri = menus['Paket Original']!;
      final sambalIjo = menus['Sambal Ijo']!;

      // Create Open Bill with 2 items
      var order = await db.createOrder(
        defaultMode: OrderMode.dineIn,
        isOpenBill: true,
        tableTag: 'Meja 4',
        lines: [
          CartLineInput(
            menuItemId: paketOri.id!,
            qty: 1,
            orderMode: OrderMode.dineIn,
          ),
          CartLineInput(
            menuItemId: sambalIjo.id!,
            qty: 2,
            orderMode: OrderMode.dineIn,
          ),
        ],
        nowMs: 2000,
      );
      expect(order.status, OrderStatus.open);
      expect(order.totalRevenue, 21000);

      // + Item (Takeaway)
      order = await db.addItemsToOpenOrder(
        orderId: order.id,
        lines: [
          CartLineInput(
            menuItemId: paketOri.id!,
            qty: 1,
            orderMode: OrderMode.takeaway,
          ),
        ],
        nowMs: 2500,
      );
      expect(order.totalRevenue, 36000);

      // - Item (cancel the Sambal Ijo line)
      final items = await db.getOrderItems(order.id);
      final sambalLine = items.firstWhere((i) => i.menuName == 'Sambal Ijo');
      order = await db.cancelOpenOrderItem(
        orderId: order.id,
        orderItemId: sambalLine.id,
        nowMs: 3000,
      );
      expect(order.totalRevenue, 30000);

      // Edit menu recipe AFTER sale (change Paket Original to require 5 boxes!)
      await db.saveMenuItem(MenuItem(
        id: paketOri.id,
        name: paketOri.name,
        category: paketOri.category,
        price: paketOri.price,
        components: [
          MenuComponent(
            refType: RefType.l0,
            refId: (await db.listWarehouseItems())
                .firstWhere((i) => i.name == 'Styrofoam Box')
                .id!,
            qty: 5,
            takeawayOnly: true,
          ),
        ],
      ));

      // Void the whole order -> must restore remaining items ONLY and use
      // historical deductions (ignoring the edited 5-box recipe).
      order = await db.voidOrder(
        orderId: order.id,
        reason: 'Batal tamu pergi',
        nowMs: 4000,
      );
      expect(order.status, OrderStatus.voided);

      final l0End = {
        for (final i in await db.listWarehouseItems()) i.name: i.stockBase
      };
      final l1End = {
        for (final r in await db.listSubRecipes()) r.name: r.prepStock
      };

      for (final name in l0Start.keys) {
        expect(l0End[name], closeTo(l0Start[name]!, 0.001), reason: 'L0 $name');
      }
      for (final name in l1Start.keys) {
        expect(l1End[name], closeTo(l1Start[name]!, 0.001), reason: 'L1 $name');
      }
    });
  });

  group('Cash Drawer Shift & Live Sales Recap', () {
    test('handles same-session void, cross-session cash refund, QRIS, and OPEX',
        () async {
      final db = await openTestDb();
      addTearDown(db.close);
      await seedTestFixture(db, nowMs: 1000);

      final paketOri = (await db.listMenuItems())
          .firstWhere((m) => m.name == 'Paket Original');
      final beras =
          (await db.listWarehouseItems()).firstWhere((i) => i.name == 'Beras');

      // Session 1: Modal Awal Rp 100.000
      await db.updateOpeningCash(100000, nowMs: 10000);

      // 1) Cash sale Rp 30.000 (2x Paket Ori)
      final cashOrderKeep = await db.createOrder(
        defaultMode: OrderMode.dineIn,
        paymentMethod: PaymentMethod.cash,
        cashReceived: 30000,
        lines: [
          CartLineInput(
            menuItemId: paketOri.id!,
            qty: 2,
            orderMode: OrderMode.dineIn,
          ),
        ],
        nowMs: 11000,
      );

      // 2) Cash sale Rp 15.000 then voided in SAME session -> net 0 cash impact
      final sameSessionVoid = await db.createOrder(
        defaultMode: OrderMode.dineIn,
        paymentMethod: PaymentMethod.cash,
        cashReceived: 20000,
        lines: [
          CartLineInput(
            menuItemId: paketOri.id!,
            qty: 1,
            orderMode: OrderMode.dineIn,
          ),
        ],
        nowMs: 12000,
      );
      await db.voidOrder(orderId: sameSessionVoid.id, nowMs: 12500);

      // 3) QRIS sale Rp 15.000 (discount Rp 2.000 -> Rp 13.000)
      await db.createOrder(
        defaultMode: OrderMode.takeaway,
        paymentMethod: PaymentMethod.qris,
        discount: 2000,
        lines: [
          CartLineInput(
            menuItemId: paketOri.id!,
            qty: 1,
            orderMode: OrderMode.takeaway,
          ),
        ],
        nowMs: 13000,
      );

      // 4) QRIS sale voided -> must NOT touch cash drawer
      final qrisVoid = await db.createOrder(
        defaultMode: OrderMode.dineIn,
        paymentMethod: PaymentMethod.qris,
        lines: [
          CartLineInput(
            menuItemId: paketOri.id!,
            qty: 1,
            orderMode: OrderMode.dineIn,
          ),
        ],
        nowMs: 13500,
      );
      await db.voidOrder(orderId: qrisVoid.id, nowMs: 13600);

      // 5) OPEN bill voided -> must NOT touch cash drawer
      final openVoid = await db.createOrder(
        defaultMode: OrderMode.dineIn,
        isOpenBill: true,
        tableTag: 'Meja 9',
        lines: [
          CartLineInput(
            menuItemId: paketOri.id!,
            qty: 1,
            orderMode: OrderMode.dineIn,
          ),
        ],
        nowMs: 14000,
      );
      await db.voidOrder(orderId: openVoid.id, nowMs: 14100);

      // 6) Purchases & OPEX (kas_kasir vs kas_owner)
      await db.recordPurchase(
        l0Id: beras.id!,
        purchaseQty: 0.2,
        totalCost: 20000,
        fundingSource: FundingSource.kasKasir,
        nowMs: 15000,
      );
      await db.recordPurchase(
        l0Id: beras.id!,
        purchaseQty: 0.5,
        totalCost: 50000,
        fundingSource: FundingSource.kasOwner,
        nowMs: 15100,
      );
      await db.recordExpense(
        category: 'Gas & Es Batu',
        amount: 10000,
        fundingSource: FundingSource.kasKasir,
        nowMs: 15200,
      );
      await db.recordExpense(
        category: 'Listrik',
        amount: 25000,
        fundingSource: FundingSource.kasOwner,
        nowMs: 15300,
      );

      // Expected Cash Session 1: 100k + (30k + 15k) - 15k - 20k - 10k = 100k
      final summary1 = await db.getShiftSummary(nowMs: 16000);
      expect(summary1.openBillsCount, 0);
      expect(summary1.expectedCash, 100000);
      expect(summary1.qrisNetSales, 13000);

      // Live recap for Session 1 window [10000..16000]
      final recap = await db.getSalesRecap(startMs: 10000, endMs: 16000);
      expect(recap.orderCount, 2); // only the 2 PAID orders
      expect(recap.grossRevenue, 45000);
      expect(recap.totalDiscount, 2000);
      expect(recap.netRevenue, 43000);
      expect(recap.cashRevenue, 30000);
      expect(recap.qrisRevenue, 13000);
      expect(recap.warehouseSpend, 70000); // 20k + 50k
      expect(recap.opexTotal, 35000); // 10k + 25k
      expect(recap.itemRecaps.single.qtySold, 3);
      expect(recap.itemRecaps.single.grossRevenue, 45000);

      // Close Session 1
      final closed1 = await db.closeSession(actualCash: 100000, nowMs: 16500);
      expect(closed1.isOpen, isFalse);
      expect(closed1.expectedCash, 100000);

      // Session 2: Modal Awal Rp 100.000, refund Session 1's Cash order (Rp 30k)
      await db.updateOpeningCash(100000, nowMs: 20000);
      await db.voidOrder(
        orderId: cashOrderKeep.id,
        reason: 'Komplain besoknya',
        nowMs: 21000,
      );
      final summary2 = await db.getShiftSummary(nowMs: 22000);
      expect(summary2.cashSales, 0);
      expect(summary2.cashRefunds, 30000);
      expect(summary2.expectedCash, 70000);
    });
  });

  group('Warehouse shopping history', () {
    test('filters by period, funding source, search, and keeps archived items',
        () async {
      final db = await openTestDb();
      addTearDown(db.close);

      final berasId = await db.saveWarehouseItem(const WarehouseItem(
        name: 'Beras',
        category: 'Dry/Oil/Gas',
        purchaseUnit: 'karung',
        baseUnit: 'g',
        conversion: 25000,
      ));
      final cabaiId = await db.saveWarehouseItem(const WarehouseItem(
        name: 'Cabai Merah',
        category: 'Produce/Bumbu',
        purchaseUnit: 'kg',
        baseUnit: 'g',
        conversion: 1000,
      ));

      await db.recordPurchase(
        l0Id: berasId,
        purchaseQty: 1,
        totalCost: 300000,
        fundingSource: FundingSource.kasOwner,
        note: 'Agen Beras Jaya',
        nowMs: 1000,
      );
      await db.recordPurchase(
        l0Id: cabaiId,
        purchaseQty: 2,
        totalCost: 90000,
        fundingSource: FundingSource.kasKasir,
        note: 'Pasar Pagi',
        nowMs: 2000,
      );
      // Archive Cabai Merah — historical purchase must still appear.
      await db.archiveWarehouseItem(cabaiId);

      final all = await db.listAllPurchaseHistory();
      expect(all.length, 2);
      expect(all.first.itemName, 'Cabai Merah');
      expect(all.first.movement.totalCost, 90000);
      expect(all.last.itemName, 'Beras');

      final kasirOnly = await db.listAllPurchaseHistory(
        fundingSource: FundingSource.kasKasir,
      );
      expect(kasirOnly.length, 1);
      expect(kasirOnly.single.itemName, 'Cabai Merah');

      final byNote = await db.listAllPurchaseHistory(search: 'Agen');
      expect(byNote.length, 1);
      expect(byNote.single.itemName, 'Beras');

      final byName = await db.listAllPurchaseHistory(search: 'cabai');
      expect(byName.length, 1);
      expect(byName.single.movement.note, 'Pasar Pagi');

      final window = await db.listAllPurchaseHistory(startMs: 1500, endMs: 2500);
      expect(window.length, 1);
      expect(window.single.itemName, 'Cabai Merah');
    });
  });

  group('Sales trend series & bucketing', () {
    test('buckets PAID orders into hourly, weekly, monthly, and yearly points',
        () async {
      final db = await openTestDb();
      addTearDown(db.close);

      final menuId = await db.saveMenuItem(const MenuItem(
        name: 'Ayam Bakar',
        category: 'Satuan',
        price: 20000,
        components: [],
      ));

      final t1 = DateTime(2026, 6, 10, 10, 15).millisecondsSinceEpoch;
      final t2 = DateTime(2026, 6, 10, 14, 30).millisecondsSinceEpoch;
      final t3 = DateTime(2026, 6, 12, 11, 0).millisecondsSinceEpoch;

      await db.createOrder(
        defaultMode: OrderMode.dineIn,
        paymentMethod: PaymentMethod.cash,
        cashReceived: 20000,
        lines: [
          CartLineInput(
            menuItemId: menuId,
            qty: 1,
            orderMode: OrderMode.dineIn,
          ),
        ],
        nowMs: t1,
      );
      await db.createOrder(
        defaultMode: OrderMode.dineIn,
        paymentMethod: PaymentMethod.qris,
        lines: [
          CartLineInput(
            menuItemId: menuId,
            qty: 2,
            orderMode: OrderMode.dineIn,
          ),
        ],
        nowMs: t2,
      );
      // Open bill must be excluded from paid order series.
      await db.createOrder(
        defaultMode: OrderMode.dineIn,
        isOpenBill: true,
        lines: [
          CartLineInput(
            menuItemId: menuId,
            qty: 1,
            orderMode: OrderMode.dineIn,
          ),
        ],
        nowMs: t3,
      );

      final series = await db.listPaidOrderSeries(
        startMs: DateTime(2026, 6, 1).millisecondsSinceEpoch,
        endMs: DateTime(2026, 6, 30, 23, 59).millisecondsSinceEpoch,
      );
      expect(series.length, 2);

      final dayPts = buildSalesTrendPoints(
        series,
        range: RecapRange.day,
        now: DateTime(2026, 6, 10, 16, 0),
      );
      expect(dayPts.firstWhere((p) => p.label == '10:00').revenue, 20000);
      expect(dayPts.firstWhere((p) => p.label == '14:00').revenue, 40000);

      final weekPts = buildSalesTrendPoints(
        series,
        range: RecapRange.week,
        now: DateTime(2026, 6, 10, 16, 0),
      );
      expect(weekPts.length, 7);
      // 2026-06-10 is Wednesday ('Rab')
      expect(weekPts.firstWhere((p) => p.label == 'Rab').revenue, 60000);

      final monthPts = buildSalesTrendPoints(
        series,
        range: RecapRange.month,
        now: DateTime(2026, 6, 10, 16, 0),
      );
      expect(monthPts.length, 10);
      expect(monthPts.last.revenue, 60000);

      final yearPts = buildSalesTrendPoints(
        series,
        range: RecapRange.year,
        now: DateTime(2026, 6, 10, 16, 0),
      );
      expect(yearPts.length, 12);
      expect(yearPts.firstWhere((p) => p.label == 'Jun').revenue, 60000);

      final yPts = buildSalesTrendPoints(
        series,
        range: RecapRange.yesterday,
        now: DateTime(2026, 6, 11, 9, 0),
      );
      expect(yPts.firstWhere((p) => p.label == '10:00').revenue, 20000);
      expect(yPts.firstWhere((p) => p.label == '14:00').revenue, 40000);

      final cmp = buildHourlyComparisonRevenue(series, dayPts);
      expect(cmp[dayPts.indexWhere((p) => p.label == '10:00')], 20000);
      expect(cmp[dayPts.indexWhere((p) => p.label == '14:00')], 40000);
    });

    test('WhatsApp report lists every OPEX item on the day', () async {
      final db = await openTestDb();
      addTearDown(db.close);

      await db.recordExpense(
        category: 'Es Batu',
        amount: 10000,
        fundingSource: FundingSource.kasKasir,
        note: 'Warung depan',
        nowMs: 1500,
      );
      await db.recordExpense(
        category: 'Gas LPG',
        amount: 22000,
        fundingSource: FundingSource.kasOwner,
        note: 'Tabung 3kg',
        nowMs: 2000,
      );

      final recap = await db.getSalesRecap(startMs: 0, endMs: 5000);
      final shift = await db.getShiftSummary(nowMs: 2500);
      final expenses = await db.listExpenses(startMs: 0, endMs: 5000);
      final wa = buildWhatsAppReportText(
        storeName: 'SiAyam Pusat',
        periodLabel: 'Hari Ini',
        recap: recap,
        shift: shift,
        expenses: expenses,
      );
      expect(wa, contains('Biaya OPEX      : Rp 32.000'));
      expect(wa, contains('- Es Batu (Kas Kasir) — Warung depan: Rp 10.000'));
      expect(wa, contains('- Gas LPG (Kas Owner) — Tabung 3kg: Rp 22.000'));
    });
  });

  group('Stock movement & OPEX history transparency queries', () {
    test('listStockMovements returns all L0/L1 movements and filters by type/search/date',
        () async {
      final db = await openTestDb();
      addTearDown(db.close);

      final ayamId = await db.saveWarehouseItem(const WarehouseItem(
        name: 'Ayam Mentah',
        category: 'Protein',
        purchaseUnit: 'kg',
        baseUnit: 'g',
        conversion: 1000,
      ));
      final prepId = await db.saveSubRecipe(SubRecipe(
        name: 'Ayam Ungkep',
        outputUnit: 'ptg',
        yieldQty: 10,
        trackPrepStock: true,
        ingredients: [RecipeIngredient(l0Id: ayamId, qtyBase: 1000)],
      ));

      await db.recordPurchase(
        l0Id: ayamId,
        purchaseQty: 2,
        totalCost: 70000,
        fundingSource: FundingSource.kasKasir,
        note: 'Supplier Ayam',
        nowMs: 1000,
      );
      await db.cookBatch(
        subRecipeId: prepId,
        batchMultiplier: 1,
        note: 'Batch Pagi',
        nowMs: 2000,
      );
      await db.recordOpname(
        refType: RefType.l0,
        refId: ayamId,
        actualStock: 950,
        note: 'Susut timbang',
        nowMs: 3000,
      );
      await db.recordWaste(
        refType: RefType.l1,
        refId: prepId,
        qty: 1,
        note: 'Gosong',
        nowMs: 4000,
      );

      final all = await db.listStockMovements();
      // purchase + batchOut + batchIn + opname + waste = 5
      expect(all.length, 5);
      expect(all.first.movement.movementType, MovementType.waste);
      expect(all.first.itemName, 'Ayam Ungkep');
      expect(all.first.baseUnit, 'ptg');

      final batchOnly = await db.listStockMovements(
        movementTypes: const [MovementType.batchIn, MovementType.batchOut],
      );
      expect(batchOnly.length, 2);

      final opnameOnly = await db.listStockMovements(
        movementTypes: const [MovementType.opname],
      );
      expect(opnameOnly.length, 1);
      expect(opnameOnly.single.movement.qtyDelta, -50);

      final bySearch = await db.listStockMovements(search: 'Ungkep');
      expect(bySearch.length, 2); // batchIn + waste on Ayam Ungkep

      final byWindow = await db.listStockMovements(startMs: 2500, endMs: 4500);
      expect(byWindow.length, 2); // opname + waste
    });

    test('listExpenses filters by fundingSource, search, and date range',
        () async {
      final db = await openTestDb();
      addTearDown(db.close);

      await db.recordExpense(
        category: 'Gas LPG',
        amount: 22000,
        fundingSource: FundingSource.kasKasir,
        note: 'Warung depan',
        nowMs: 1000,
      );
      await db.recordExpense(
        category: 'Listrik',
        amount: 150000,
        fundingSource: FundingSource.kasOwner,
        note: 'Token bulanan',
        nowMs: 2000,
      );
      await db.recordExpense(
        category: 'Es Batu',
        amount: 10000,
        fundingSource: FundingSource.kasKasir,
        note: 'Sore',
        nowMs: 3000,
      );

      final all = await db.listExpenses();
      expect(all.length, 3);
      expect(all.first.category, 'Es Batu');

      final ownerOnly = await db.listExpenses(
        fundingSource: FundingSource.kasOwner,
      );
      expect(ownerOnly.length, 1);
      expect(ownerOnly.single.category, 'Listrik');

      final byNote = await db.listExpenses(search: 'Token');
      expect(byNote.length, 1);
      expect(byNote.single.amount, 150000);

      final byCat = await db.listExpenses(search: 'gas');
      expect(byCat.length, 1);
      expect(byCat.single.amount, 22000);

      final byWindow = await db.listExpenses(startMs: 1500, endMs: 3500);
      expect(byWindow.length, 2);
    });

    test('listDailySalesRecaps aggregates multi-day sales, purchases, waste, and OPEX',
        () async {
      final db = await openTestDb();
      addTearDown(db.close);

      final day1 = DateTime(2026, 6, 10, 10, 0).millisecondsSinceEpoch;
      final day1Late = DateTime(2026, 6, 10, 18, 30).millisecondsSinceEpoch;
      final day2 = DateTime(2026, 6, 11, 11, 0).millisecondsSinceEpoch;
      final day3 = DateTime(2026, 6, 12, 9, 0).millisecondsSinceEpoch;

      await seedTestFixture(db, nowMs: day1);
      final menus = {for (final m in await db.listMenuItems()) m.name: m};
      final paketOri = menus['Paket Original']!;

      // Day 1: 1 Cash order (Rp 15k - Rp 2k diskon = Rp 13k) + 1 QRIS order (Rp 15k) + 1 Void (excluded)
      await db.createOrder(
        defaultMode: OrderMode.dineIn,
        lines: [
          CartLineInput(
            menuItemId: paketOri.id!,
            qty: 1,
            orderMode: OrderMode.dineIn,
          ),
        ],
        paymentMethod: PaymentMethod.cash,
        discount: 2000,
        cashReceived: 20000,
        nowMs: day1,
      );
      await db.createOrder(
        defaultMode: OrderMode.takeaway,
        lines: [
          CartLineInput(
            menuItemId: paketOri.id!,
            qty: 1,
            orderMode: OrderMode.takeaway,
          ),
        ],
        paymentMethod: PaymentMethod.qris,
        nowMs: day1Late,
      );
      final voided = await db.createOrder(
        defaultMode: OrderMode.dineIn,
        lines: [
          CartLineInput(
            menuItemId: paketOri.id!,
            qty: 1,
            orderMode: OrderMode.dineIn,
          ),
        ],
        paymentMethod: PaymentMethod.cash,
        cashReceived: 15000,
        nowMs: day1Late,
      );
      await db.voidOrder(orderId: voided.id, reason: 'Salah', nowMs: day1Late);
      await db.recordExpense(
        category: 'Es Batu',
        amount: 10000,
        fundingSource: FundingSource.kasKasir,
        nowMs: day1,
      );

      // Day 2: 1 QRIS order (Rp 30k) + OPEX Rp 25k
      await db.createOrder(
        defaultMode: OrderMode.dineIn,
        lines: [
          CartLineInput(
            menuItemId: paketOri.id!,
            qty: 2,
            orderMode: OrderMode.dineIn,
          ),
        ],
        paymentMethod: PaymentMethod.qris,
        nowMs: day2,
      );
      await db.recordExpense(
        category: 'Gas LPG',
        amount: 25000,
        fundingSource: FundingSource.kasOwner,
        nowMs: day2,
      );

      // Day 3: OPEX only (0 sales)
      await db.recordExpense(
        category: 'Listrik',
        amount: 50000,
        fundingSource: FundingSource.kasOwner,
        nowMs: day3,
      );

      final history = await db.listDailySalesRecaps();
      expect(history.length, 3);

      // Ordered newest first: Day 3 -> Day 2 -> Day 1
      expect(
        history[0].dayStartMs,
        DateTime(2026, 6, 12).millisecondsSinceEpoch,
      );
      expect(history[0].orderCount, 0);
      expect(history[0].netRevenue, 0);
      expect(history[0].opexTotal, 50000);
      expect(history[0].netCash, -50000);

      expect(
        history[1].dayStartMs,
        DateTime(2026, 6, 11).millisecondsSinceEpoch,
      );
      expect(history[1].orderCount, 1);
      expect(history[1].netRevenue, 30000);
      expect(history[1].qrisRevenue, 30000);
      expect(history[1].cashRevenue, 0);
      expect(history[1].opexTotal, 25000);

      expect(
        history[2].dayStartMs,
        DateTime(2026, 6, 10).millisecondsSinceEpoch,
      );
      expect(history[2].orderCount, 2);
      expect(history[2].grossRevenue, 30000);
      expect(history[2].totalDiscount, 2000);
      expect(history[2].netRevenue, 28000);
      expect(history[2].cashRevenue, 13000);
      expect(history[2].qrisRevenue, 15000);
      expect(history[2].opexTotal, 10000);
      expect(history[2].warehouseSpend, 1010000);

      // Historical WA report works without active ShiftSummary
      final day2Recap = await db.getSalesRecap(
        startMs: history[1].dayStartMs,
        endMs: history[1].dayEndMs,
      );
      final wa = buildWhatsAppReportText(
        storeName: 'SiAyam',
        periodLabel: 'Kam, 11/06/2026',
        recap: day2Recap,
      );
      expect(wa, contains('*LAPORAN SiAyam — Kam, 11/06/2026*'));
      expect(wa, contains('*PENGELUARAN*'));
      expect(wa, isNot(contains('Modal Awal Shift')));
    });
  });
}
