import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../core/costing.dart';
import 'models.dart';

// ponytail: single-device local SQLite repository (no multi-layer repo/usecase boilerplate);
// ceiling: offline single tablet, no cloud sync; add UUIDs + sync outbox if multi-device is ever needed.
class AppDb {
  AppDb._(this._db, this.dbPath);

  final Database _db;
  final String dbPath;

  static const int schemaVersion = 3;

  Database get raw => _db;

  static Future<AppDb> open({
    DatabaseFactory? factory,
    String? path,
  }) async {
    final dbFactory = factory ?? databaseFactory;
    final resolvedPath =
        path ?? p.join(await dbFactory.getDatabasesPath(), 'siayam.db');
    final db = await dbFactory.openDatabase(
      resolvedPath,
      options: OpenDatabaseOptions(
        version: schemaVersion,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON');
        },
        onCreate: _onCreate,
        onUpgrade: _onUpgrade,
      ),
    );
    return AppDb._(db, resolvedPath);
  }

  static Future<void> _createImportedLedgerTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS imported_ledger (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        source_name TEXT NOT NULL,
        imported_at INTEGER NOT NULL,
        entry_type TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        title TEXT NOT NULL,
        subtitle TEXT NOT NULL DEFAULT '',
        payment_method TEXT,
        funding_source TEXT,
        revenue INTEGER NOT NULL DEFAULT 0,
        hpp INTEGER NOT NULL DEFAULT 0,
        discount INTEGER NOT NULL DEFAULT 0,
        expense INTEGER NOT NULL DEFAULT 0,
        waste INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_imported_ledger_src ON imported_ledger(source_name, created_at)',
    );
  }

  static Future<void> _onUpgrade(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    if (oldVersion < 2) {
      await _createImportedLedgerTable(db);
    }
    // Note: schemaVersion remains 3 so existing v3 installs never trigger a
    // SQLite downgrade error after scheduled operational was removed.
  }

  static Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE warehouse_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        category TEXT NOT NULL,
        purchase_unit TEXT NOT NULL,
        base_unit TEXT NOT NULL,
        conversion REAL NOT NULL CHECK (conversion > 0),
        yield_pct REAL NOT NULL DEFAULT 100 CHECK (yield_pct > 0 AND yield_pct <= 100),
        wac_base_cost REAL NOT NULL DEFAULT 0,
        stock_base REAL NOT NULL DEFAULT 0,
        min_alert REAL NOT NULL DEFAULT 0,
        is_archived INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE sub_recipes (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        output_unit TEXT NOT NULL,
        yield_qty REAL NOT NULL CHECK (yield_qty > 0),
        track_prep_stock INTEGER NOT NULL DEFAULT 0,
        prep_stock REAL NOT NULL DEFAULT 0,
        prep_wac REAL NOT NULL DEFAULT 0,
        ingredients_json TEXT NOT NULL,
        is_archived INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE menu_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        category TEXT NOT NULL,
        price INTEGER NOT NULL CHECK (price >= 0),
        components_json TEXT NOT NULL,
        is_archived INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE cash_sessions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        opened_at INTEGER NOT NULL,
        closed_at INTEGER,
        opening_cash INTEGER NOT NULL DEFAULT 0,
        expected_cash INTEGER,
        actual_cash INTEGER,
        qris_total INTEGER,
        note TEXT NOT NULL DEFAULT ''
      )
    ''');

    await db.execute('''
      CREATE TABLE orders (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        order_no TEXT NOT NULL UNIQUE,
        created_at INTEGER NOT NULL,
        paid_at INTEGER,
        paid_session_id INTEGER REFERENCES cash_sessions(id),
        voided_at INTEGER,
        void_session_id INTEGER REFERENCES cash_sessions(id),
        void_reason TEXT,
        table_tag TEXT NOT NULL DEFAULT '',
        default_mode TEXT NOT NULL,
        status TEXT NOT NULL,
        payment_method TEXT,
        discount INTEGER NOT NULL DEFAULT 0 CHECK (discount >= 0),
        cash_received INTEGER NOT NULL DEFAULT 0,
        total_revenue INTEGER NOT NULL DEFAULT 0,
        total_hpp INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE order_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        order_id INTEGER NOT NULL REFERENCES orders(id) ON DELETE CASCADE,
        menu_item_id INTEGER NOT NULL REFERENCES menu_items(id),
        menu_name TEXT NOT NULL,
        order_mode TEXT NOT NULL,
        qty INTEGER NOT NULL CHECK (qty > 0),
        unit_price INTEGER NOT NULL,
        unit_hpp INTEGER NOT NULL,
        note TEXT NOT NULL DEFAULT '',
        is_canceled INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE stock_movements (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        created_at INTEGER NOT NULL,
        session_id INTEGER REFERENCES cash_sessions(id),
        ref_type TEXT NOT NULL,
        ref_id INTEGER NOT NULL,
        movement_type TEXT NOT NULL,
        qty_delta REAL NOT NULL,
        unit_cost REAL NOT NULL DEFAULT 0,
        total_cost INTEGER NOT NULL DEFAULT 0,
        source_id INTEGER,
        funding_source TEXT,
        note TEXT NOT NULL DEFAULT ''
      )
    ''');

    await db.execute('''
      CREATE TABLE expenses (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        session_id INTEGER REFERENCES cash_sessions(id),
        created_at INTEGER NOT NULL,
        category TEXT NOT NULL,
        amount INTEGER NOT NULL CHECK (amount >= 0),
        funding_source TEXT NOT NULL,
        note TEXT NOT NULL DEFAULT ''
      )
    ''');

    await db.execute('''
      CREATE TABLE app_settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');

    await db.execute(
        'CREATE INDEX idx_orders_paid ON orders(status, paid_at)');
    await db.execute(
        'CREATE INDEX idx_order_items_order ON order_items(order_id, is_canceled)');
    await db.execute(
        'CREATE INDEX idx_movements_source ON stock_movements(movement_type, source_id)');
    await db.execute(
        'CREATE INDEX idx_movements_ref ON stock_movements(ref_type, ref_id, created_at)');
    await db.execute(
        'CREATE INDEX idx_expenses_session ON expenses(session_id, created_at)');

    await _createImportedLedgerTable(db);

    // ponytail: no PIN/auth lock (single-operator tablet);
    // ceiling: anyone using the tablet can access HPP, Void, and Backup; add roles/PIN if multi-staff is needed.
    await db.insert('app_settings', {'key': 'store_name', 'value': 'SiAyam'});
    await db.insert('app_settings', {'key': 'order_counter', 'value': '0'});
  }

  Future<void> close() => _db.close();

  int _now(int? nowMs) => nowMs ?? DateTime.now().millisecondsSinceEpoch;

  // ── Settings ───────────────────────────────────────────────────────────────

  Future<String?> getSetting(String key) async {
    final rows = await _db.query(
      'app_settings',
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['value'] as String;
  }

  Future<void> setSetting(String key, String value) async {
    await _db.insert(
      'app_settings',
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<AppMode?> getAppMode() async =>
      AppMode.fromDb(await getSetting('app_mode'));

  Future<void> setAppMode(AppMode mode) => setSetting('app_mode', mode.db);

  // ── Level 0: Warehouse Master ──────────────────────────────────────────────

  Future<List<WarehouseItem>> listWarehouseItems({
    bool includeArchived = false,
  }) async {
    final rows = await _db.query(
      'warehouse_items',
      where: includeArchived ? null : 'is_archived = 0',
      orderBy: 'category ASC, name ASC',
    );
    return rows.map(WarehouseItem.fromMap).toList();
  }

  Future<int> saveWarehouseItem(WarehouseItem item) async {
    if (item.conversion <= 0) {
      throw ArgumentError('Conversion must be > 0');
    }
    if (item.yieldPct <= 0 || item.yieldPct > 100) {
      throw ArgumentError('Yield % must be in (0, 100]');
    }
    if (item.minAlert < 0) {
      throw ArgumentError('Min alert must be >= 0');
    }
    if (item.id == null) {
      return _db.insert('warehouse_items', item.toMap());
    }
    await _db.update(
      'warehouse_items',
      item.toMap(),
      where: 'id = ?',
      whereArgs: [item.id],
    );
    return item.id!;
  }

  Future<void> archiveWarehouseItem(int id, {bool archived = true}) async {
    await _db.update(
      'warehouse_items',
      {'is_archived': archived ? 1 : 0},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> recordPurchase({
    required int l0Id,
    required double purchaseQty,
    required int totalCost,
    required FundingSource fundingSource,
    String note = '',
    int? nowMs,
  }) async {
    if (purchaseQty <= 0) {
      throw ArgumentError('Purchase qty must be > 0');
    }
    if (totalCost < 0) {
      throw ArgumentError('Total cost must be >= 0');
    }
    final ts = _now(nowMs);
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'warehouse_items',
        where: 'id = ?',
        whereArgs: [l0Id],
        limit: 1,
      );
      if (rows.isEmpty) throw StateError('Warehouse item $l0Id not found');
      final item = WarehouseItem.fromMap(rows.first);

      final addedBase = calcAddedUsableBase(
        purchaseQty: purchaseQty,
        conversion: item.conversion,
        yieldPct: item.yieldPct,
      );
      final newWac = calcSafeWac(
        currentStockBase: item.stockBase,
        currentWac: item.wacBaseCost,
        addedBase: addedBase,
        totalPurchaseCost: totalCost,
      );
      final newStock = item.stockBase + addedBase;
      final effectiveUnitCost = totalCost / addedBase;

      int? sessionId;
      if (fundingSource == FundingSource.kasKasir) {
        sessionId = await _getOrOpenSessionIdTx(txn, ts);
      }

      await txn.update(
        'warehouse_items',
        {'stock_base': newStock, 'wac_base_cost': newWac},
        where: 'id = ?',
        whereArgs: [l0Id],
      );

      await txn.insert('stock_movements', {
        'created_at': ts,
        'session_id': sessionId,
        'ref_type': RefType.l0.db,
        'ref_id': l0Id,
        'movement_type': MovementType.purchase.db,
        'qty_delta': addedBase,
        'unit_cost': effectiveUnitCost,
        'total_cost': totalCost,
        'funding_source': fundingSource.db,
        'note': note,
      });
    });
  }

  Future<void> recordOpname({
    required RefType refType,
    required int refId,
    required double actualStock,
    String note = '',
    int? nowMs,
  }) async {
    final ts = _now(nowMs);
    await _db.transaction((txn) async {
      final (currentStock, currentWac) =
          await _loadStockAndWacTx(txn, refType, refId);
      final delta = actualStock - currentStock;
      await _setStockTx(txn, refType, refId, actualStock);
      await txn.insert('stock_movements', {
        'created_at': ts,
        'ref_type': refType.db,
        'ref_id': refId,
        'movement_type': MovementType.opname.db,
        'qty_delta': delta,
        'unit_cost': currentWac,
        'total_cost': (delta.abs() * currentWac).round(),
        'note': note,
      });
    });
  }

  // ponytail: Outlet simplified stock reuses warehouse_items (conversion=1, yield=100, wac=0);
  // ceiling: no central-kitchen transfer ledger; split into a dedicated stock_transfers table if inter-branch sync is ever added.
  Future<void> adjustSimpleStock({
    required int l0Id,
    required double delta,
    String note = '',
    int? nowMs,
  }) async {
    if (delta == 0) return;
    final ts = _now(nowMs);
    await _db.transaction((txn) async {
      final (currentStock, currentWac) =
          await _loadStockAndWacTx(txn, RefType.l0, l0Id);
      final nextStock = currentStock + delta;
      await _setStockTx(txn, RefType.l0, l0Id, nextStock);
      await txn.insert('stock_movements', {
        'created_at': ts,
        'ref_type': RefType.l0.db,
        'ref_id': l0Id,
        'movement_type': MovementType.opname.db,
        'qty_delta': delta,
        'unit_cost': currentWac,
        'total_cost': 0,
        'note': note,
      });
    });
  }

  Future<void> recordWaste({
    required RefType refType,
    required int refId,
    required double qty,
    String note = '',
    int? nowMs,
  }) async {
    if (qty <= 0) throw ArgumentError('Waste qty must be > 0');
    final ts = _now(nowMs);
    await _db.transaction((txn) async {
      final (currentStock, currentWac) =
          await _loadStockAndWacTx(txn, refType, refId);
      await _setStockTx(txn, refType, refId, currentStock - qty);
      await txn.insert('stock_movements', {
        'created_at': ts,
        'ref_type': refType.db,
        'ref_id': refId,
        'movement_type': MovementType.waste.db,
        'qty_delta': -qty,
        'unit_cost': currentWac,
        'total_cost': (qty * currentWac).round(),
        'note': note,
      });
    });
  }

  Future<List<StockMovement>> listPurchaseHistory(
    int l0Id, {
    int limit = 20,
  }) async {
    final rows = await _db.query(
      'stock_movements',
      where: 'ref_type = ? AND ref_id = ? AND movement_type = ?',
      whereArgs: [RefType.l0.db, l0Id, MovementType.purchase.db],
      orderBy: 'created_at DESC, id DESC',
      limit: limit,
    );
    return rows.map(StockMovement.fromMap).toList();
  }

  // ponytail: queries stock_movements directly with a 200-row cap (no separate audit table or migration);
  // ceiling: history view caps at 200 rows per filter without paging; add offset/cursor + (movement_type, created_at) index if volume grows.
  Future<List<StockMovementEntry>> listStockMovements({
    List<MovementType>? movementTypes,
    FundingSource? fundingSource,
    String? search,
    int? startMs,
    int? endMs,
    int limit = 200,
  }) async {
    final where = <String>[];
    final args = <Object?>[];

    if (movementTypes != null && movementTypes.isNotEmpty) {
      final placeholders = List.filled(movementTypes.length, '?').join(',');
      where.add('sm.movement_type IN ($placeholders)');
      args.addAll(movementTypes.map((e) => e.db));
    }
    if (fundingSource != null) {
      where.add('sm.funding_source = ?');
      args.add(fundingSource.db);
    }
    if (startMs != null && endMs != null) {
      where.add('sm.created_at BETWEEN ? AND ?');
      args.addAll([startMs, endMs]);
    }
    if (search != null && search.trim().isNotEmpty) {
      final q = '%${search.trim()}%';
      where.add("(COALESCE(w.name, sr.name, '') LIKE ? OR sm.note LIKE ?)");
      args.addAll([q, q]);
    }

    final whereSql = where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}';
    final rows = await _db.rawQuery(
      '''
      SELECT
        sm.*,
        COALESCE(w.name, sr.name, '#' || sm.ref_id) AS item_name,
        COALESCE(w.category, 'Prep L1') AS item_category,
        COALESCE(w.base_unit, sr.output_unit, '') AS item_base_unit
      FROM stock_movements sm
      LEFT JOIN warehouse_items w ON sm.ref_type = 'l0' AND w.id = sm.ref_id
      LEFT JOIN sub_recipes sr ON sm.ref_type = 'l1' AND sr.id = sm.ref_id
      $whereSql
      ORDER BY sm.created_at DESC, sm.id DESC
      LIMIT ?
      ''',
      [...args, limit],
    );
    return rows
        .map((r) => StockMovementEntry(
              movement: StockMovement.fromMap(r),
              itemName: r['item_name'] as String,
              itemCategory: r['item_category'] as String,
              baseUnit: r['item_base_unit'] as String,
            ))
        .toList();
  }

  Future<List<PurchaseHistoryEntry>> listAllPurchaseHistory({
    FundingSource? fundingSource,
    String? search,
    int? startMs,
    int? endMs,
    int limit = 200,
  }) =>
      listStockMovements(
        movementTypes: const [MovementType.purchase],
        fundingSource: fundingSource,
        search: search,
        startMs: startMs,
        endMs: endMs,
        limit: limit,
      );

  // ── Level 1: Sub-Recipes ───────────────────────────────────────────────────

  Future<List<SubRecipe>> listSubRecipes({bool includeArchived = false}) async {
    final rows = await _db.query(
      'sub_recipes',
      where: includeArchived ? null : 'is_archived = 0',
      orderBy: 'name ASC',
    );
    return rows.map(SubRecipe.fromMap).toList();
  }

  Future<int> saveSubRecipe(SubRecipe recipe) async {
    if (recipe.yieldQty <= 0) {
      throw ArgumentError('Yield qty must be > 0');
    }
    if (recipe.id == null) {
      return _db.insert('sub_recipes', recipe.toMap());
    }
    await _db.update(
      'sub_recipes',
      recipe.toMap(),
      where: 'id = ?',
      whereArgs: [recipe.id],
    );
    return recipe.id!;
  }

  Future<void> archiveSubRecipe(int id, {bool archived = true}) async {
    await _db.update(
      'sub_recipes',
      {'is_archived': archived ? 1 : 0},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// "Masak +Batch": deducts L0 ingredients and increments L1 prepStock + prepWac.
  Future<void> cookBatch({
    required int subRecipeId,
    double batchMultiplier = 1,
    String note = '',
    int? nowMs,
  }) async {
    if (batchMultiplier <= 0) {
      throw ArgumentError('batchMultiplier must be > 0');
    }
    final ts = _now(nowMs);
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'sub_recipes',
        where: 'id = ?',
        whereArgs: [subRecipeId],
        limit: 1,
      );
      if (rows.isEmpty) throw StateError('SubRecipe $subRecipeId not found');
      final recipe = SubRecipe.fromMap(rows.first);
      final l0Map = await _loadL0MapTx(txn);

      var batchCostDouble = 0.0;
      for (final ing in recipe.ingredients) {
        final l0 = l0Map[ing.l0Id];
        if (l0 == null) continue;
        final usedQty = ing.qtyBase * batchMultiplier;
        final cost = usedQty * l0.wacBaseCost;
        batchCostDouble += cost;

        await txn.rawUpdate(
          'UPDATE warehouse_items SET stock_base = stock_base - ? WHERE id = ?',
          [usedQty, ing.l0Id],
        );
        await txn.insert('stock_movements', {
          'created_at': ts,
          'ref_type': RefType.l0.db,
          'ref_id': ing.l0Id,
          'movement_type': MovementType.batchOut.db,
          'qty_delta': -usedQty,
          'unit_cost': l0.wacBaseCost,
          'total_cost': cost.round(),
          'source_id': subRecipeId,
          'note': note.isEmpty ? 'Masak ${recipe.name}' : note,
        });
      }

      final addedPrep = recipe.yieldQty * batchMultiplier;
      final batchTotalCost = batchCostDouble.round();
      final newPrepWac = calcSafeWac(
        currentStockBase: recipe.prepStock,
        currentWac: recipe.prepWac,
        addedBase: addedPrep,
        totalPurchaseCost: batchTotalCost,
      );
      final newPrepStock = recipe.prepStock + addedPrep;

      await txn.update(
        'sub_recipes',
        {'prep_stock': newPrepStock, 'prep_wac': newPrepWac},
        where: 'id = ?',
        whereArgs: [subRecipeId],
      );

      await txn.insert('stock_movements', {
        'created_at': ts,
        'ref_type': RefType.l1.db,
        'ref_id': subRecipeId,
        'movement_type': MovementType.batchIn.db,
        'qty_delta': addedPrep,
        'unit_cost': batchTotalCost / addedPrep,
        'total_cost': batchTotalCost,
        'source_id': subRecipeId,
        'note': note.isEmpty ? 'Masak ${recipe.name}' : note,
      });
    });
  }

  // ── Level 2: Menu Items ────────────────────────────────────────────────────

  Future<List<MenuItem>> listMenuItems({bool includeArchived = false}) async {
    final rows = await _db.query(
      'menu_items',
      where: includeArchived ? null : 'is_archived = 0',
      orderBy: 'category ASC, name ASC',
    );
    return rows.map(MenuItem.fromMap).toList();
  }

  Future<int> saveMenuItem(MenuItem item) async {
    if (item.price < 0) throw ArgumentError('Price must be >= 0');
    if (item.id == null) {
      return _db.insert('menu_items', item.toMap());
    }
    await _db.update(
      'menu_items',
      item.toMap(),
      where: 'id = ?',
      whereArgs: [item.id],
    );
    return item.id!;
  }

  Future<void> archiveMenuItem(int id, {bool archived = true}) async {
    await _db.update(
      'menu_items',
      {'is_archived': archived ? 1 : 0},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  // ── POS Orders & Open Bills ────────────────────────────────────────────────

  Future<OrderRecord> createOrder({
    required List<CartLineInput> lines,
    required OrderMode defaultMode,
    String tableTag = '',
    int discount = 0,
    PaymentMethod? paymentMethod,
    int cashReceived = 0,
    bool isOpenBill = false,
    int? nowMs,
  }) async {
    if (lines.isEmpty) throw ArgumentError('Order must have at least 1 item');
    if (discount < 0) throw ArgumentError('Discount must be >= 0');
    if (!isOpenBill && paymentMethod == null) {
      throw ArgumentError('Payment method required for immediate checkout');
    }
    final ts = _now(nowMs);

    return _db.transaction((txn) async {
      final l0Map = await _loadL0MapTx(txn);
      final l1Map = await _loadL1MapTx(txn);
      final menuMap = await _loadMenuMapTx(txn);

      var subtotal = 0;
      var totalHpp = 0;
      final prepared = <({
        CartLineInput line,
        MenuItem menu,
        int unitHpp,
        List<StockDeduction> deductions,
      })>[];

      for (final line in lines) {
        if (line.qty <= 0) throw ArgumentError('Line qty must be > 0');
        final menu = menuMap[line.menuItemId];
        if (menu == null) {
          throw StateError('Menu item ${line.menuItemId} not found');
        }
        final unitHpp = calcMenuUnitHpp(
          menu,
          mode: line.orderMode,
          l0Map: l0Map,
          l1Map: l1Map,
        );
        final deductions = expandMenuDeductions(
          menu,
          orderQty: line.qty,
          mode: line.orderMode,
          l0Map: l0Map,
          l1Map: l1Map,
        );
        subtotal += menu.price * line.qty;
        totalHpp += unitHpp * line.qty;
        prepared.add((
          line: line,
          menu: menu,
          unitHpp: unitHpp,
          deductions: deductions,
        ));
      }

      if (discount > subtotal) {
        throw ArgumentError('Discount ($discount) exceeds subtotal ($subtotal)');
      }
      final totalRevenue = subtotal - discount;
      final effectiveCash = !isOpenBill && paymentMethod == PaymentMethod.cash
          ? cashReceived
          : 0;
      if (!isOpenBill &&
          paymentMethod == PaymentMethod.cash &&
          effectiveCash < totalRevenue) {
        throw ArgumentError('Cash received is less than total');
      }

      final paidSessionId =
          isOpenBill ? null : await _getOrOpenSessionIdTx(txn, ts);
      final orderNo = await _nextOrderNoTx(txn);

      final orderId = await txn.insert('orders', {
        'order_no': orderNo,
        'created_at': ts,
        'paid_at': isOpenBill ? null : ts,
        'paid_session_id': paidSessionId,
        'table_tag': tableTag,
        'default_mode': defaultMode.db,
        'status': isOpenBill ? OrderStatus.open.db : OrderStatus.paid.db,
        'payment_method': isOpenBill ? null : paymentMethod!.db,
        'discount': discount,
        'cash_received': effectiveCash,
        'total_revenue': totalRevenue,
        'total_hpp': totalHpp,
      });

      for (final p in prepared) {
        final orderItemId = await txn.insert('order_items', {
          'order_id': orderId,
          'menu_item_id': p.menu.id,
          'menu_name': p.menu.name,
          'order_mode': p.line.orderMode.db,
          'qty': p.line.qty,
          'unit_price': p.menu.price,
          'unit_hpp': p.unitHpp,
          'note': p.line.note,
          'is_canceled': 0,
        });
        await _applySaleDeductionsTx(
          txn,
          orderItemId: orderItemId,
          deductions: p.deductions,
          ts: ts,
          note: orderNo,
        );
      }

      final row = (await txn.query(
        'orders',
        where: 'id = ?',
        whereArgs: [orderId],
        limit: 1,
      ))
          .first;
      return OrderRecord.fromMap(row);
    });
  }

  Future<OrderRecord> addItemsToOpenOrder({
    required int orderId,
    required List<CartLineInput> lines,
    int? nowMs,
  }) async {
    if (lines.isEmpty) throw ArgumentError('Must add at least 1 item');
    final ts = _now(nowMs);

    return _db.transaction((txn) async {
      final order = await _requireOrderTx(txn, orderId);
      if (order.status != OrderStatus.open) {
        throw StateError('Only OPEN orders can be modified');
      }
      final l0Map = await _loadL0MapTx(txn);
      final l1Map = await _loadL1MapTx(txn);
      final menuMap = await _loadMenuMapTx(txn);

      for (final line in lines) {
        if (line.qty <= 0) throw ArgumentError('Line qty must be > 0');
        final menu = menuMap[line.menuItemId];
        if (menu == null) {
          throw StateError('Menu item ${line.menuItemId} not found');
        }
        final unitHpp = calcMenuUnitHpp(
          menu,
          mode: line.orderMode,
          l0Map: l0Map,
          l1Map: l1Map,
        );
        final deductions = expandMenuDeductions(
          menu,
          orderQty: line.qty,
          mode: line.orderMode,
          l0Map: l0Map,
          l1Map: l1Map,
        );
        final orderItemId = await txn.insert('order_items', {
          'order_id': orderId,
          'menu_item_id': menu.id,
          'menu_name': menu.name,
          'order_mode': line.orderMode.db,
          'qty': line.qty,
          'unit_price': menu.price,
          'unit_hpp': unitHpp,
          'note': line.note,
          'is_canceled': 0,
        });
        await _applySaleDeductionsTx(
          txn,
          orderItemId: orderItemId,
          deductions: deductions,
          ts: ts,
          note: order.orderNo,
        );
      }

      return _recalcOpenOrderTotalsTx(txn, orderId);
    });
  }

  Future<OrderRecord> cancelOpenOrderItem({
    required int orderId,
    required int orderItemId,
    int? nowMs,
  }) async {
    final ts = _now(nowMs);
    return _db.transaction((txn) async {
      final order = await _requireOrderTx(txn, orderId);
      if (order.status != OrderStatus.open) {
        throw StateError('Only OPEN orders can cancel items');
      }
      final itemRows = await txn.query(
        'order_items',
        where: 'id = ? AND order_id = ?',
        whereArgs: [orderItemId, orderId],
        limit: 1,
      );
      if (itemRows.isEmpty) {
        throw StateError('Order item $orderItemId not found');
      }
      final item = OrderItemRecord.fromMap(itemRows.first);
      if (item.isCanceled) {
        throw StateError('Order item $orderItemId already canceled');
      }

      await txn.update(
        'order_items',
        {'is_canceled': 1},
        where: 'id = ?',
        whereArgs: [orderItemId],
      );
      await _restoreMovementsForOrderItemsTx(
        txn,
        [orderItemId],
        ts: ts,
        note: 'Batal item ${order.orderNo}',
      );
      return _recalcOpenOrderTotalsTx(txn, orderId);
    });
  }

  Future<OrderRecord> settleOpenOrder({
    required int orderId,
    required PaymentMethod paymentMethod,
    int? discount,
    int cashReceived = 0,
    int? nowMs,
  }) async {
    final ts = _now(nowMs);
    return _db.transaction((txn) async {
      final order = await _requireOrderTx(txn, orderId);
      if (order.status != OrderStatus.open) {
        throw StateError('Only OPEN orders can be settled');
      }
      final (subtotal, totalHpp, activeCount) =
          await _sumActiveOrderItemsTx(txn, orderId);
      if (activeCount == 0) {
        throw StateError('Cannot settle an empty order; void it instead');
      }
      final effectiveDiscount = discount ?? order.discount;
      if (effectiveDiscount < 0 || effectiveDiscount > subtotal) {
        throw ArgumentError('Invalid discount $effectiveDiscount');
      }
      final totalRevenue = subtotal - effectiveDiscount;
      final effectiveCash =
          paymentMethod == PaymentMethod.cash ? cashReceived : 0;
      if (paymentMethod == PaymentMethod.cash && effectiveCash < totalRevenue) {
        throw ArgumentError('Cash received is less than total');
      }

      final sessionId = await _getOrOpenSessionIdTx(txn, ts);
      await txn.update(
        'orders',
        {
          'status': OrderStatus.paid.db,
          'paid_at': ts,
          'paid_session_id': sessionId,
          'payment_method': paymentMethod.db,
          'discount': effectiveDiscount,
          'cash_received': effectiveCash,
          'total_revenue': totalRevenue,
          'total_hpp': totalHpp,
        },
        where: 'id = ?',
        whereArgs: [orderId],
      );
      return _requireOrderTx(txn, orderId);
    });
  }

  Future<OrderRecord> voidOrder({
    required int orderId,
    String reason = '',
    int? nowMs,
  }) async {
    final ts = _now(nowMs);
    return _db.transaction((txn) async {
      final order = await _requireOrderTx(txn, orderId);
      if (order.status == OrderStatus.voided) {
        throw StateError('Order ${order.orderNo} already voided');
      }

      // Only restore stock for items NOT already canceled via "- Item".
      final activeRows = await txn.query(
        'order_items',
        columns: ['id'],
        where: 'order_id = ? AND is_canceled = 0',
        whereArgs: [orderId],
      );
      final activeIds = activeRows.map((r) => r['id'] as int).toList();
      if (activeIds.isNotEmpty) {
        await txn.update(
          'order_items',
          {'is_canceled': 1},
          where: 'order_id = ? AND is_canceled = 0',
          whereArgs: [orderId],
        );
        await _restoreMovementsForOrderItemsTx(
          txn,
          activeIds,
          ts: ts,
          note: 'Void ${order.orderNo}',
        );
      }

      int? voidSessionId;
      if (order.status == OrderStatus.paid &&
          order.paymentMethod == PaymentMethod.cash) {
        voidSessionId = await _getOrOpenSessionIdTx(txn, ts);
      } else {
        voidSessionId = await _findActiveSessionIdTx(txn);
      }

      await txn.update(
        'orders',
        {
          'status': OrderStatus.voided.db,
          'voided_at': ts,
          'void_session_id': voidSessionId,
          'void_reason': reason,
        },
        where: 'id = ?',
        whereArgs: [orderId],
      );
      return _requireOrderTx(txn, orderId);
    });
  }

  Future<List<OrderRecord>> listOrders({
    OrderStatus? status,
    PaymentMethod? paymentMethod,
    String? search,
    int? startMs,
    int? endMs,
    int limit = 200,
  }) async {
    final where = <String>[];
    final args = <Object?>[];
    if (status != null) {
      where.add('o.status = ?');
      args.add(status.db);
    }
    if (paymentMethod != null) {
      where.add('o.payment_method = ?');
      args.add(paymentMethod.db);
    }
    if (startMs != null && endMs != null) {
      where.add('COALESCE(o.paid_at, o.created_at) BETWEEN ? AND ?');
      args.addAll([startMs, endMs]);
    }
    if (search != null && search.trim().isNotEmpty) {
      final q = '%${search.trim()}%';
      where.add('''
        (o.order_no LIKE ? OR o.table_tag LIKE ? OR EXISTS (
          SELECT 1 FROM order_items oi
          WHERE oi.order_id = o.id AND oi.menu_name LIKE ?
        ))
      ''');
      args.addAll([q, q, q]);
    }

    final whereSql = where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}';
    final rows = await _db.rawQuery(
      'SELECT o.* FROM orders o $whereSql ORDER BY o.created_at DESC, o.id DESC LIMIT ?',
      [...args, limit],
    );
    return rows.map(OrderRecord.fromMap).toList();
  }

  Future<List<OrderItemRecord>> getOrderItems(int orderId) async {
    final rows = await _db.query(
      'order_items',
      where: 'order_id = ?',
      whereArgs: [orderId],
      orderBy: 'id ASC',
    );
    return rows.map(OrderItemRecord.fromMap).toList();
  }

  // ── Cash Sessions & Expenses ───────────────────────────────────────────────

  Future<CashSession?> getActiveSession() async {
    final rows = await _db.query(
      'cash_sessions',
      where: 'closed_at IS NULL',
      orderBy: 'id DESC',
      limit: 1,
    );
    return rows.isEmpty ? null : CashSession.fromMap(rows.first);
  }

  Future<CashSession> getOrOpenSession({int? nowMs}) async {
    final ts = _now(nowMs);
    return _db.transaction((txn) async {
      final id = await _getOrOpenSessionIdTx(txn, ts);
      final row = (await txn.query(
        'cash_sessions',
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      ))
          .first;
      return CashSession.fromMap(row);
    });
  }

  Future<CashSession> updateOpeningCash(int openingCash, {int? nowMs}) async {
    if (openingCash < 0) throw ArgumentError('Opening cash must be >= 0');
    final ts = _now(nowMs);
    return _db.transaction((txn) async {
      final id = await _getOrOpenSessionIdTx(txn, ts);
      await txn.update(
        'cash_sessions',
        {'opening_cash': openingCash},
        where: 'id = ?',
        whereArgs: [id],
      );
      final row = (await txn.query(
        'cash_sessions',
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      ))
          .first;
      return CashSession.fromMap(row);
    });
  }

  Future<int> recordExpense({
    required String category,
    required int amount,
    required FundingSource fundingSource,
    String note = '',
    int? nowMs,
  }) async {
    if (amount < 0) throw ArgumentError('Expense amount must be >= 0');
    final ts = _now(nowMs);
    return _db.transaction((txn) async {
      // Tag every expense with the active shift so close-shift OPEX list shows
      // both kas_kasir and kas_owner items; cash drawer still filters kas_kasir only.
      final sessionId = await _getOrOpenSessionIdTx(txn, ts);
      return txn.insert('expenses', {
        'session_id': sessionId,
        'created_at': ts,
        'category': category,
        'amount': amount,
        'funding_source': fundingSource.db,
        'note': note,
      });
    });
  }

  // ponytail: queries expenses directly with a 200-row cap (no pagination or separate summary table);
  // ceiling: OPEX history view caps at 200 rows per filter; add offset/cursor + (created_at) index if volume grows.
  Future<List<ExpenseRecord>> listExpenses({
    FundingSource? fundingSource,
    String? search,
    int? startMs,
    int? endMs,
    int limit = 200,
  }) async {
    final where = <String>[];
    final args = <Object?>[];

    if (fundingSource != null) {
      where.add('funding_source = ?');
      args.add(fundingSource.db);
    }
    if (startMs != null && endMs != null) {
      where.add('created_at BETWEEN ? AND ?');
      args.addAll([startMs, endMs]);
    }
    if (search != null && search.trim().isNotEmpty) {
      final q = '%${search.trim()}%';
      where.add('(category LIKE ? OR note LIKE ?)');
      args.addAll([q, q]);
    }

    final rows = await _db.query(
      'expenses',
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'created_at DESC, id DESC',
      limit: limit,
    );
    return rows.map(ExpenseRecord.fromMap).toList();
  }

  Future<ShiftSummary> _computeShiftSummaryTx(
    DatabaseExecutor db,
    CashSession session,
  ) async {
    final openBillsCount = Sqflite.firstIntValue(await db.rawQuery(
          "SELECT COUNT(*) FROM orders WHERE status = 'OPEN'",
        )) ??
        0;

    // Cash collected in this session (includes orders later voided so
    // cashSales - cashRefunds nets to 0 for same-session voids).
    final cashSales = Sqflite.firstIntValue(await db.rawQuery(
          '''
          SELECT COALESCE(SUM(total_revenue), 0) FROM orders
          WHERE paid_session_id = ? AND payment_method = 'cash'
            AND status IN ('PAID', 'VOID')
          ''',
          [session.id],
        )) ??
        0;

    // Cash refunded out of this session's drawer (only PAID Cash orders;
    // ignores voided OPEN or QRIS orders, handles next-day cash refunds).
    final cashRefunds = Sqflite.firstIntValue(await db.rawQuery(
          '''
          SELECT COALESCE(SUM(total_revenue), 0) FROM orders
          WHERE void_session_id = ? AND payment_method = 'cash'
            AND paid_at IS NOT NULL
          ''',
          [session.id],
        )) ??
        0;

    final qrisNetSales = Sqflite.firstIntValue(await db.rawQuery(
          '''
          SELECT COALESCE(SUM(total_revenue), 0) FROM orders
          WHERE paid_session_id = ? AND payment_method = 'qris'
            AND status = 'PAID'
          ''',
          [session.id],
        )) ??
        0;

    final cashDrawerPurchases = Sqflite.firstIntValue(await db.rawQuery(
          '''
          SELECT COALESCE(SUM(total_cost), 0) FROM stock_movements
          WHERE session_id = ? AND movement_type = 'purchase'
            AND funding_source = 'kas_kasir'
          ''',
          [session.id],
        )) ??
        0;

    final cashDrawerOpex = Sqflite.firstIntValue(await db.rawQuery(
          '''
          SELECT COALESCE(SUM(amount), 0) FROM expenses
          WHERE session_id = ? AND funding_source = 'kas_kasir'
          ''',
          [session.id],
        )) ??
        0;

    final expenseRows = await db.query(
      'expenses',
      where: 'session_id = ? OR (session_id IS NULL AND created_at >= ?)',
      whereArgs: [session.id, session.openedAt],
      orderBy: 'created_at DESC, id DESC',
    );
    final shiftExpenses = expenseRows.map(ExpenseRecord.fromMap).toList();

    return ShiftSummary(
      session: session,
      openBillsCount: openBillsCount,
      cashSales: cashSales,
      cashRefunds: cashRefunds,
      qrisNetSales: qrisNetSales,
      cashDrawerPurchases: cashDrawerPurchases,
      cashDrawerOpex: cashDrawerOpex,
      shiftExpenses: shiftExpenses,
    );
  }

  Future<ShiftSummary> getShiftSummary({int? sessionId, int? nowMs}) async {
    final ts = _now(nowMs);
    final session = sessionId != null
        ? CashSession.fromMap((await _db.query(
            'cash_sessions',
            where: 'id = ?',
            whereArgs: [sessionId],
            limit: 1,
          ))
            .first)
        : await getOrOpenSession(nowMs: ts);
    return _computeShiftSummaryTx(_db, session);
  }

  Future<CashSession> closeSession({
    required int actualCash,
    String note = '',
    int? nowMs,
  }) async {
    if (actualCash < 0) throw ArgumentError('Actual cash must be >= 0');
    final ts = _now(nowMs);
    return _db.transaction((txn) async {
      final sessionId = await _getOrOpenSessionIdTx(txn, ts);
      final sessionRow = (await txn.query(
        'cash_sessions',
        where: 'id = ?',
        whereArgs: [sessionId],
        limit: 1,
      ))
          .first;
      final session = CashSession.fromMap(sessionRow);
      if (!session.isOpen) {
        throw StateError('Session ${session.id} is already closed');
      }

      final summary = await _computeShiftSummaryTx(txn, session);
      await txn.update(
        'cash_sessions',
        {
          'closed_at': ts,
          'expected_cash': summary.expectedCash,
          'actual_cash': actualCash,
          'qris_total': summary.qrisNetSales,
          'note': note,
        },
        where: 'id = ?',
        whereArgs: [session.id],
      );
      final closedRow = (await txn.query(
        'cash_sessions',
        where: 'id = ?',
        whereArgs: [session.id],
        limit: 1,
      ))
          .first;
      return CashSession.fromMap(closedRow);
    });
  }

  // ── Live SQLite Sales Recap (No Archive Table) ─────────────────────────────

  Future<SalesRecap> getSalesRecap({
    required int startMs,
    required int endMs,
  }) async {
    final orderAgg = (await _db.rawQuery(
      '''
      SELECT
        COUNT(*) AS order_count,
        COALESCE(SUM(total_revenue + discount), 0) AS gross_revenue,
        COALESCE(SUM(discount), 0) AS total_discount,
        COALESCE(SUM(total_revenue), 0) AS net_revenue,
        COALESCE(SUM(CASE WHEN payment_method = 'cash' THEN total_revenue ELSE 0 END), 0) AS cash_revenue,
        COALESCE(SUM(CASE WHEN payment_method = 'qris' THEN total_revenue ELSE 0 END), 0) AS qris_revenue,
        COALESCE(SUM(total_hpp), 0) AS total_hpp
      FROM orders
      WHERE status = 'PAID' AND paid_at BETWEEN ? AND ?
      ''',
      [startMs, endMs],
    ))
        .first;

    final warehouseSpend = Sqflite.firstIntValue(await _db.rawQuery(
          '''
          SELECT COALESCE(SUM(total_cost), 0) FROM stock_movements
          WHERE movement_type = 'purchase' AND created_at BETWEEN ? AND ?
          ''',
          [startMs, endMs],
        )) ??
        0;

    final wasteCost = Sqflite.firstIntValue(await _db.rawQuery(
          '''
          SELECT COALESCE(SUM(total_cost), 0) FROM stock_movements
          WHERE movement_type = 'waste' AND created_at BETWEEN ? AND ?
          ''',
          [startMs, endMs],
        )) ??
        0;

    final opexTotal = Sqflite.firstIntValue(await _db.rawQuery(
          '''
          SELECT COALESCE(SUM(amount), 0) FROM expenses
          WHERE created_at BETWEEN ? AND ?
          ''',
          [startMs, endMs],
        )) ??
        0;

    final itemRows = await _db.rawQuery(
      '''
      SELECT
        oi.menu_item_id,
        oi.menu_name,
        COALESCE(SUM(oi.qty), 0) AS qty_sold,
        COALESCE(SUM(oi.qty * oi.unit_price), 0) AS gross_revenue,
        COALESCE(SUM(oi.qty * oi.unit_hpp), 0) AS total_hpp
      FROM order_items oi
      INNER JOIN orders o ON o.id = oi.order_id
      WHERE o.status = 'PAID'
        AND o.paid_at BETWEEN ? AND ?
        AND oi.is_canceled = 0
      GROUP BY oi.menu_item_id, oi.menu_name
      ORDER BY qty_sold DESC, gross_revenue DESC
      ''',
      [startMs, endMs],
    );

    final itemRecaps = itemRows
        .map((r) => MenuItemRecap(
              menuItemId: r['menu_item_id'] as int,
              menuName: r['menu_name'] as String,
              qtySold: (r['qty_sold'] as num).toInt(),
              grossRevenue: (r['gross_revenue'] as num).toInt(),
              totalHpp: (r['total_hpp'] as num).toInt(),
            ))
        .toList();

    final lowStockRows = await _db.query(
      'warehouse_items',
      where: 'is_archived = 0 AND min_alert > 0 AND stock_base <= min_alert',
      orderBy: 'stock_base ASC',
    );

    return SalesRecap(
      orderCount: (orderAgg['order_count'] as num).toInt(),
      grossRevenue: (orderAgg['gross_revenue'] as num).toInt(),
      totalDiscount: (orderAgg['total_discount'] as num).toInt(),
      netRevenue: (orderAgg['net_revenue'] as num).toInt(),
      cashRevenue: (orderAgg['cash_revenue'] as num).toInt(),
      qrisRevenue: (orderAgg['qris_revenue'] as num).toInt(),
      totalHpp: (orderAgg['total_hpp'] as num).toInt(),
      warehouseSpend: warehouseSpend,
      opexTotal: opexTotal,
      wasteCost: wasteCost,
      itemRecaps: itemRecaps,
      lowStockItems: lowStockRows.map(WarehouseItem.fromMap).toList(),
    );
  }

  Future<List<({int paidAt, int revenue, int profit})>> listPaidOrderSeries({
    required int startMs,
    required int endMs,
  }) async {
    final rows = await _db.rawQuery(
      '''
      SELECT paid_at, total_revenue, (total_revenue - total_hpp) AS profit
      FROM orders
      WHERE status = 'PAID' AND paid_at BETWEEN ? AND ?
      ORDER BY paid_at ASC
      ''',
      [startMs, endMs],
    );
    return rows
        .map((r) => (
              paidAt: r['paid_at'] as int,
              revenue: (r['total_revenue'] as num).toInt(),
              profit: (r['profit'] as num).toInt(),
            ))
        .toList();
  }

  // ponytail: aggregates live orders/movements/expenses by SQLite local date with a 365-day cap (no daily archive table);
  // ceiling: scans up to 365 distinct days directly from live tables; add pagination or a materialized daily_recaps table if multi-year volume slows down.
  Future<List<DailySalesRecap>> listDailySalesRecaps({
    int? startMs,
    int? endMs,
    int limit = 365,
  }) async {
    final hasWindow = startMs != null && endMs != null;
    final rangeArgs = hasWindow ? [startMs, endMs] : const <Object?>[];

    final orderRows = await _db.rawQuery(
      '''
      SELECT
        date(paid_at / 1000, 'unixepoch', 'localtime') AS day_key,
        COUNT(*) AS order_count,
        COALESCE(SUM(total_revenue + discount), 0) AS gross_revenue,
        COALESCE(SUM(discount), 0) AS total_discount,
        COALESCE(SUM(total_revenue), 0) AS net_revenue,
        COALESCE(SUM(CASE WHEN payment_method = 'cash' THEN total_revenue ELSE 0 END), 0) AS cash_revenue,
        COALESCE(SUM(CASE WHEN payment_method = 'qris' THEN total_revenue ELSE 0 END), 0) AS qris_revenue,
        COALESCE(SUM(total_hpp), 0) AS total_hpp
      FROM orders
      WHERE status = 'PAID' AND paid_at IS NOT NULL
        ${hasWindow ? 'AND paid_at BETWEEN ? AND ?' : ''}
      GROUP BY day_key
      ''',
      rangeArgs,
    );

    final moveRows = await _db.rawQuery(
      '''
      SELECT
        date(created_at / 1000, 'unixepoch', 'localtime') AS day_key,
        COALESCE(SUM(CASE WHEN movement_type = 'purchase' THEN total_cost ELSE 0 END), 0) AS warehouse_spend,
        COALESCE(SUM(CASE WHEN movement_type = 'waste' THEN total_cost ELSE 0 END), 0) AS waste_cost
      FROM stock_movements
      WHERE movement_type IN ('purchase', 'waste')
        ${hasWindow ? 'AND created_at BETWEEN ? AND ?' : ''}
      GROUP BY day_key
      ''',
      rangeArgs,
    );

    final expenseRows = await _db.rawQuery(
      '''
      SELECT
        date(created_at / 1000, 'unixepoch', 'localtime') AS day_key,
        COALESCE(SUM(amount), 0) AS opex_total
      FROM expenses
      ${hasWindow ? 'WHERE created_at BETWEEN ? AND ?' : ''}
      GROUP BY day_key
      ''',
      rangeArgs,
    );

    final ordersByDay = <String, Map<String, Object?>>{
      for (final r in orderRows)
        if (r['day_key'] is String) r['day_key'] as String: r,
    };
    final movesByDay = <String, Map<String, Object?>>{
      for (final r in moveRows)
        if (r['day_key'] is String) r['day_key'] as String: r,
    };
    final expensesByDay = <String, int>{
      for (final r in expenseRows)
        if (r['day_key'] is String)
          r['day_key'] as String: (r['opex_total'] as num).toInt(),
    };

    final allDays = <String>{
      ...ordersByDay.keys,
      ...movesByDay.keys,
      ...expensesByDay.keys,
    }.toList()
      ..sort((a, b) => b.compareTo(a));

    final capped = limit > 0 && allDays.length > limit
        ? allDays.sublist(0, limit)
        : allDays;

    int intOf(Map<String, Object?>? row, String key) =>
        row == null ? 0 : (row[key] as num?)?.toInt() ?? 0;

    return [
      for (final key in capped)
        () {
          final p = key.split('-');
          final dayStartMs = DateTime(
            int.parse(p[0]),
            int.parse(p[1]),
            int.parse(p[2]),
          ).millisecondsSinceEpoch;
          final o = ordersByDay[key];
          final m = movesByDay[key];
          return DailySalesRecap(
            dayStartMs: dayStartMs,
            orderCount: intOf(o, 'order_count'),
            grossRevenue: intOf(o, 'gross_revenue'),
            totalDiscount: intOf(o, 'total_discount'),
            netRevenue: intOf(o, 'net_revenue'),
            cashRevenue: intOf(o, 'cash_revenue'),
            qrisRevenue: intOf(o, 'qris_revenue'),
            totalHpp: intOf(o, 'total_hpp'),
            warehouseSpend: intOf(m, 'warehouse_spend'),
            opexTotal: expensesByDay[key] ?? 0,
            wasteCost: intOf(m, 'waste_cost'),
          );
        }(),
    ];
  }

  // ── Cross-Device Imported Ledger & Combined View ───────────────────────────

  // ponytail: replaces all imported rows per source_name instead of per-row UUID merge;
  // ceiling: re-importing overwrites that device's snapshot; two devices must use distinct source names on import.
  Future<int> replaceImportedSource({
    required String sourceName,
    required List<LedgerEntry> entries,
    int? nowMs,
  }) async {
    final trimmed = sourceName.trim();
    if (trimmed.isEmpty) throw ArgumentError('Source name must not be empty');
    final ts = _now(nowMs);
    return _db.transaction((txn) async {
      await txn.delete(
        'imported_ledger',
        where: 'source_name = ?',
        whereArgs: [trimmed],
      );
      for (final e in entries) {
        await txn.insert('imported_ledger', {
          'source_name': trimmed,
          'imported_at': ts,
          'entry_type': e.entryType.db,
          'created_at': e.createdAt,
          'title': e.title,
          'subtitle': e.subtitle,
          'payment_method': e.paymentMethod?.db,
          'funding_source': e.fundingSource?.db,
          'revenue': e.revenue,
          'hpp': e.hpp,
          'discount': e.discount,
          'expense': e.expense,
          'waste': e.waste,
        });
      }
      return entries.length;
    });
  }

  Future<void> deleteImportedSource(String sourceName) async {
    await _db.delete(
      'imported_ledger',
      where: 'source_name = ?',
      whereArgs: [sourceName],
    );
  }

  Future<List<LedgerEntry>> loadLocalLedgerEntries({
    int? startMs,
    int? endMs,
  }) async {
    final storeName = (await getSetting('store_name')) ?? 'SiAyam';
    final hasWindow = startMs != null && endMs != null;
    final rangeArgs = hasWindow ? [startMs, endMs] : const <Object?>[];

    final saleRows = await _db.rawQuery(
      '''
      SELECT order_no, paid_at, table_tag, payment_method, discount,
             total_revenue, total_hpp
      FROM orders
      WHERE status = 'PAID' ${hasWindow ? 'AND paid_at BETWEEN ? AND ?' : ''}
      ORDER BY paid_at DESC, id DESC
      ''',
      rangeArgs,
    );

    final moveRows = await _db.rawQuery(
      '''
      SELECT sm.created_at, sm.movement_type, sm.qty_delta, sm.total_cost,
             sm.funding_source, sm.note,
             COALESCE(w.name, sr.name, '#' || sm.ref_id) AS item_name,
             COALESCE(w.base_unit, sr.output_unit, '') AS unit
      FROM stock_movements sm
      LEFT JOIN warehouse_items w ON sm.ref_type = 'l0' AND w.id = sm.ref_id
      LEFT JOIN sub_recipes sr ON sm.ref_type = 'l1' AND sr.id = sm.ref_id
      WHERE sm.movement_type IN ('purchase', 'waste')
        ${hasWindow ? 'AND sm.created_at BETWEEN ? AND ?' : ''}
      ORDER BY sm.created_at DESC, sm.id DESC
      ''',
      rangeArgs,
    );

    final expenseRows = await _db.rawQuery(
      '''
      SELECT created_at, category, amount, funding_source, note
      FROM expenses
      ${hasWindow ? 'WHERE created_at BETWEEN ? AND ?' : ''}
      ORDER BY created_at DESC, id DESC
      ''',
      rangeArgs,
    );

    final out = <LedgerEntry>[
      for (final r in saleRows)
        LedgerEntry(
          sourceName: storeName,
          isLocal: true,
          entryType: LedgerEntryType.sale,
          createdAt: r['paid_at'] as int,
          title: r['order_no'] as String,
          subtitle: (r['table_tag'] as String?) ?? '',
          paymentMethod: PaymentMethod.fromDb(r['payment_method'] as String?),
          revenue: (r['total_revenue'] as num).toInt(),
          hpp: (r['total_hpp'] as num).toInt(),
          discount: (r['discount'] as num).toInt(),
        ),
      for (final r in moveRows)
        () {
          final isPurchase = (r['movement_type'] as String) == 'purchase';
          final qty = ((r['qty_delta'] as num).toDouble()).abs();
          final unit = (r['unit'] as String?) ?? '';
          final note = (r['note'] as String?) ?? '';
          final qtyText =
              '${isPurchase ? '+' : '-'}${qty == qty.roundToDouble() ? qty.round() : qty.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '')} $unit'
                  .trim();
          final sub = note.isEmpty ? qtyText : '$qtyText • $note';
          final cost = (r['total_cost'] as num).toInt();
          return LedgerEntry(
            sourceName: storeName,
            isLocal: true,
            entryType:
                isPurchase ? LedgerEntryType.purchase : LedgerEntryType.waste,
            createdAt: r['created_at'] as int,
            title: r['item_name'] as String,
            subtitle: sub,
            fundingSource: r['funding_source'] == null
                ? null
                : FundingSource.fromDb(r['funding_source'] as String),
            expense: isPurchase ? cost : 0,
            waste: isPurchase ? 0 : cost,
          );
        }(),
      for (final r in expenseRows)
        LedgerEntry(
          sourceName: storeName,
          isLocal: true,
          entryType: LedgerEntryType.opex,
          createdAt: r['created_at'] as int,
          title: r['category'] as String,
          subtitle: (r['note'] as String?) ?? '',
          fundingSource: FundingSource.fromDb(r['funding_source'] as String),
          expense: (r['amount'] as num).toInt(),
        ),
    ];
    out.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return out;
  }

  Future<CombinedLedgerData> loadCombinedLedger({
    int? startMs,
    int? endMs,
  }) async {
    final storeName = (await getSetting('store_name')) ?? 'SiAyam';
    final localEntries = await loadLocalLedgerEntries(
      startMs: startMs,
      endMs: endMs,
    );
    final localSummary = LedgerSummary.fromEntries(
      sourceName: storeName,
      isLocal: true,
      entries: localEntries,
    );

    // Always list all known imported sources (even if 0 entries fall in current date filter)
    final sourceRows = await _db.rawQuery('''
      SELECT source_name, MAX(imported_at) AS imported_at
      FROM imported_ledger
      GROUP BY source_name
      ORDER BY imported_at DESC, source_name ASC
    ''');

    final hasWindow = startMs != null && endMs != null;
    final impRows = await _db.query(
      'imported_ledger',
      where: hasWindow ? 'created_at BETWEEN ? AND ?' : null,
      whereArgs: hasWindow ? [startMs, endMs] : null,
      orderBy: 'created_at DESC, id DESC',
    );

    final impBySource = <String, List<LedgerEntry>>{
      for (final r in sourceRows) r['source_name'] as String: <LedgerEntry>[],
    };
    final allImportedEntries = <LedgerEntry>[];
    for (final r in impRows) {
      final src = r['source_name'] as String;
      final entry = LedgerEntry(
        sourceName: src,
        isLocal: false,
        entryType: LedgerEntryType.fromDb(r['entry_type'] as String),
        createdAt: r['created_at'] as int,
        title: r['title'] as String,
        subtitle: (r['subtitle'] as String?) ?? '',
        paymentMethod: PaymentMethod.fromDb(r['payment_method'] as String?),
        fundingSource: r['funding_source'] == null
            ? null
            : FundingSource.fromDb(r['funding_source'] as String),
        revenue: (r['revenue'] as num).toInt(),
        hpp: (r['hpp'] as num).toInt(),
        discount: (r['discount'] as num).toInt(),
        expense: (r['expense'] as num).toInt(),
        waste: (r['waste'] as num).toInt(),
      );
      allImportedEntries.add(entry);
      impBySource.putIfAbsent(src, () => <LedgerEntry>[]).add(entry);
    }

    final importedSummaries = [
      for (final r in sourceRows)
        LedgerSummary.fromEntries(
          sourceName: r['source_name'] as String,
          isLocal: false,
          importedAt: (r['imported_at'] as num).toInt(),
          entries: impBySource[r['source_name'] as String] ?? const [],
        ),
    ];

    final totalSummary = LedgerSummary.combine([
      localSummary,
      ...importedSummaries,
    ]);

    final combinedEntries = [...localEntries, ...allImportedEntries]
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

    return CombinedLedgerData(
      localSummary: localSummary,
      importedSummaries: importedSummaries,
      totalSummary: totalSummary,
      entries: combinedEntries,
    );
  }

  // ── Internal Transaction Helpers ───────────────────────────────────────────

  Future<Map<int, WarehouseItem>> _loadL0MapTx(Transaction txn) async {
    final rows = await txn.query('warehouse_items');
    return {for (final r in rows) r['id'] as int: WarehouseItem.fromMap(r)};
  }

  Future<Map<int, SubRecipe>> _loadL1MapTx(Transaction txn) async {
    final rows = await txn.query('sub_recipes');
    return {for (final r in rows) r['id'] as int: SubRecipe.fromMap(r)};
  }

  Future<Map<int, MenuItem>> _loadMenuMapTx(Transaction txn) async {
    final rows = await txn.query('menu_items');
    return {for (final r in rows) r['id'] as int: MenuItem.fromMap(r)};
  }

  Future<(double, double)> _loadStockAndWacTx(
    Transaction txn,
    RefType refType,
    int refId,
  ) async {
    if (refType == RefType.l0) {
      final rows = await txn.query(
        'warehouse_items',
        columns: ['stock_base', 'wac_base_cost'],
        where: 'id = ?',
        whereArgs: [refId],
        limit: 1,
      );
      if (rows.isEmpty) throw StateError('Warehouse item $refId not found');
      return (
        (rows.first['stock_base'] as num).toDouble(),
        (rows.first['wac_base_cost'] as num).toDouble(),
      );
    } else {
      final rows = await txn.query(
        'sub_recipes',
        columns: ['prep_stock', 'prep_wac'],
        where: 'id = ?',
        whereArgs: [refId],
        limit: 1,
      );
      if (rows.isEmpty) throw StateError('SubRecipe $refId not found');
      return (
        (rows.first['prep_stock'] as num).toDouble(),
        (rows.first['prep_wac'] as num).toDouble(),
      );
    }
  }

  Future<void> _setStockTx(
    Transaction txn,
    RefType refType,
    int refId,
    double value,
  ) async {
    if (refType == RefType.l0) {
      await txn.update(
        'warehouse_items',
        {'stock_base': value},
        where: 'id = ?',
        whereArgs: [refId],
      );
    } else {
      await txn.update(
        'sub_recipes',
        {'prep_stock': value},
        where: 'id = ?',
        whereArgs: [refId],
      );
    }
  }

  Future<void> _applySaleDeductionsTx(
    Transaction txn, {
    required int orderItemId,
    required List<StockDeduction> deductions,
    required int ts,
    required String note,
  }) async {
    for (final d in deductions) {
      if (d.refType == RefType.l0) {
        await txn.rawUpdate(
          'UPDATE warehouse_items SET stock_base = stock_base - ? WHERE id = ?',
          [d.qty, d.refId],
        );
      } else {
        await txn.rawUpdate(
          'UPDATE sub_recipes SET prep_stock = prep_stock - ? WHERE id = ?',
          [d.qty, d.refId],
        );
      }
      await txn.insert('stock_movements', {
        'created_at': ts,
        'ref_type': d.refType.db,
        'ref_id': d.refId,
        'movement_type': MovementType.sale.db,
        'qty_delta': -d.qty,
        'unit_cost': d.unitCost,
        'total_cost': (d.qty * d.unitCost).round(),
        'source_id': orderItemId,
        'note': note,
      });
    }
  }

  Future<void> _restoreMovementsForOrderItemsTx(
    Transaction txn,
    List<int> orderItemIds, {
    required int ts,
    required String note,
  }) async {
    if (orderItemIds.isEmpty) return;
    final placeholders = List.filled(orderItemIds.length, '?').join(',');
    final saleMoves = await txn.rawQuery(
      '''
      SELECT * FROM stock_movements
      WHERE movement_type = 'sale' AND source_id IN ($placeholders)
      ''',
      orderItemIds,
    );
    for (final m in saleMoves) {
      final refType = RefType.fromDb(m['ref_type'] as String);
      final refId = m['ref_id'] as int;
      final restoreQty = -((m['qty_delta'] as num).toDouble());
      final unitCost = (m['unit_cost'] as num).toDouble();
      final totalCost = m['total_cost'] as int;
      final sourceId = m['source_id'] as int;

      if (refType == RefType.l0) {
        await txn.rawUpdate(
          'UPDATE warehouse_items SET stock_base = stock_base + ? WHERE id = ?',
          [restoreQty, refId],
        );
      } else {
        await txn.rawUpdate(
          'UPDATE sub_recipes SET prep_stock = prep_stock + ? WHERE id = ?',
          [restoreQty, refId],
        );
      }
      await txn.insert('stock_movements', {
        'created_at': ts,
        'ref_type': refType.db,
        'ref_id': refId,
        'movement_type': MovementType.voidRestore.db,
        'qty_delta': restoreQty,
        'unit_cost': unitCost,
        'total_cost': totalCost,
        'source_id': sourceId,
        'note': note,
      });
    }
  }

  Future<int?> _findActiveSessionIdTx(Transaction txn) async {
    final rows = await txn.query(
      'cash_sessions',
      columns: ['id'],
      where: 'closed_at IS NULL',
      orderBy: 'id DESC',
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['id'] as int;
  }

  Future<int> _getOrOpenSessionIdTx(Transaction txn, int ts) async {
    final active = await _findActiveSessionIdTx(txn);
    if (active != null) return active;
    return txn.insert('cash_sessions', {
      'opened_at': ts,
      'opening_cash': 0,
      'note': '',
    });
  }

  Future<String> _nextOrderNoTx(Transaction txn) async {
    final rows = await txn.query(
      'app_settings',
      where: 'key = ?',
      whereArgs: ['order_counter'],
      limit: 1,
    );
    final next = (rows.isEmpty ? 0 : int.parse(rows.first['value'] as String)) + 1;
    await txn.insert(
      'app_settings',
      {'key': 'order_counter', 'value': next.toString()},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return 'ORD-${next.toString().padLeft(4, '0')}';
  }

  Future<OrderRecord> _requireOrderTx(Transaction txn, int orderId) async {
    final rows = await txn.query(
      'orders',
      where: 'id = ?',
      whereArgs: [orderId],
      limit: 1,
    );
    if (rows.isEmpty) throw StateError('Order $orderId not found');
    return OrderRecord.fromMap(rows.first);
  }

  Future<(int, int, int)> _sumActiveOrderItemsTx(
    Transaction txn,
    int orderId,
  ) async {
    final row = (await txn.rawQuery(
      '''
      SELECT
        COALESCE(SUM(qty * unit_price), 0) AS subtotal,
        COALESCE(SUM(qty * unit_hpp), 0) AS total_hpp,
        COUNT(*) AS active_count
      FROM order_items
      WHERE order_id = ? AND is_canceled = 0
      ''',
      [orderId],
    ))
        .first;
    return (
      (row['subtotal'] as num).toInt(),
      (row['total_hpp'] as num).toInt(),
      (row['active_count'] as num).toInt(),
    );
  }

  Future<OrderRecord> _recalcOpenOrderTotalsTx(
    Transaction txn,
    int orderId,
  ) async {
    final order = await _requireOrderTx(txn, orderId);
    final (subtotal, totalHpp, _) = await _sumActiveOrderItemsTx(txn, orderId);
    final clampedDiscount =
        order.discount > subtotal ? subtotal : order.discount;
    await txn.update(
      'orders',
      {
        'discount': clampedDiscount,
        'total_revenue': subtotal - clampedDiscount,
        'total_hpp': totalHpp,
      },
      where: 'id = ?',
      whereArgs: [orderId],
    );
    return _requireOrderTx(txn, orderId);
  }
}
