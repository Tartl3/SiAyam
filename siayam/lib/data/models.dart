import 'dart:convert';

enum AppMode {
  outlet('outlet'),
  kitchenCenter('kitchen_center');

  const AppMode(this.db);
  final String db;

  String get label =>
      this == AppMode.outlet ? 'Outlet' : 'Kitchen Center';

  static AppMode? fromDb(String? v) => switch (v) {
        'outlet' => AppMode.outlet,
        'kitchen_center' => AppMode.kitchenCenter,
        _ => null,
      };
}

enum RefType {
  l0('l0'),
  l1('l1');

  const RefType(this.db);
  final String db;

  static RefType fromDb(String v) => v == 'l1' ? RefType.l1 : RefType.l0;
}

enum OrderMode {
  dineIn('dine_in'),
  takeaway('takeaway');

  const OrderMode(this.db);
  final String db;

  static OrderMode fromDb(String v) =>
      v == 'takeaway' ? OrderMode.takeaway : OrderMode.dineIn;
}

enum OrderStatus {
  open('OPEN'),
  paid('PAID'),
  voided('VOID');

  const OrderStatus(this.db);
  final String db;

  static OrderStatus fromDb(String v) => switch (v) {
        'PAID' => OrderStatus.paid,
        'VOID' => OrderStatus.voided,
        _ => OrderStatus.open,
      };
}

enum PaymentMethod {
  cash('cash'),
  qris('qris');

  const PaymentMethod(this.db);
  final String db;

  static PaymentMethod? fromDb(String? v) => switch (v) {
        'cash' => PaymentMethod.cash,
        'qris' => PaymentMethod.qris,
        _ => null,
      };
}

enum FundingSource {
  kasKasir('kas_kasir'),
  kasOwner('kas_owner');

  const FundingSource(this.db);
  final String db;

  static FundingSource fromDb(String v) =>
      v == 'kas_kasir' ? FundingSource.kasKasir : FundingSource.kasOwner;
}

enum MovementType {
  purchase('purchase'),
  batchOut('batch_out'),
  batchIn('batch_in'),
  sale('sale'),
  voidRestore('void_restore'),
  opname('opname'),
  waste('waste');

  const MovementType(this.db);
  final String db;

  static MovementType fromDb(String v) =>
      MovementType.values.firstWhere((e) => e.db == v);
}

class WarehouseItem {
  const WarehouseItem({
    this.id,
    required this.name,
    required this.category,
    required this.purchaseUnit,
    required this.baseUnit,
    required this.conversion,
    this.yieldPct = 100,
    this.wacBaseCost = 0,
    this.stockBase = 0,
    this.minAlert = 0,
    this.isArchived = false,
  });

  final int? id;
  final String name;
  final String category;
  final String purchaseUnit;
  final String baseUnit;
  final double conversion;
  final double yieldPct;
  final double wacBaseCost;
  final double stockBase;
  final double minAlert;
  final bool isArchived;

  bool get isLowStock => !isArchived && minAlert > 0 && stockBase <= minAlert;

  factory WarehouseItem.fromMap(Map<String, Object?> m) => WarehouseItem(
        id: m['id'] as int?,
        name: m['name'] as String,
        category: m['category'] as String,
        purchaseUnit: m['purchase_unit'] as String,
        baseUnit: m['base_unit'] as String,
        conversion: (m['conversion'] as num).toDouble(),
        yieldPct: (m['yield_pct'] as num).toDouble(),
        wacBaseCost: (m['wac_base_cost'] as num).toDouble(),
        stockBase: (m['stock_base'] as num).toDouble(),
        minAlert: (m['min_alert'] as num).toDouble(),
        isArchived: (m['is_archived'] as int) == 1,
      );

  Map<String, Object?> toMap() => {
        if (id != null) 'id': id,
        'name': name,
        'category': category,
        'purchase_unit': purchaseUnit,
        'base_unit': baseUnit,
        'conversion': conversion,
        'yield_pct': yieldPct,
        'wac_base_cost': wacBaseCost,
        'stock_base': stockBase,
        'min_alert': minAlert,
        'is_archived': isArchived ? 1 : 0,
      };
}

class RecipeIngredient {
  const RecipeIngredient({required this.l0Id, required this.qtyBase});

  final int l0Id;
  final double qtyBase;

  factory RecipeIngredient.fromJson(Map<String, dynamic> j) => RecipeIngredient(
        l0Id: (j['l0Id'] as num).toInt(),
        qtyBase: (j['qtyBase'] as num).toDouble(),
      );

  Map<String, dynamic> toJson() => {'l0Id': l0Id, 'qtyBase': qtyBase};
}

class SubRecipe {
  const SubRecipe({
    this.id,
    required this.name,
    required this.outputUnit,
    required this.yieldQty,
    this.trackPrepStock = false,
    this.prepStock = 0,
    this.prepWac = 0,
    required this.ingredients,
    this.isArchived = false,
  });

  final int? id;
  final String name;
  final String outputUnit;
  final double yieldQty;
  final bool trackPrepStock;
  final double prepStock;
  final double prepWac;
  // ponytail: L1 only references L0 (strict 2-level tree, no recursion/cycle detection);
  // ceiling: L1 cannot nest inside L1; add refType here if multi-level prep is ever needed.
  final List<RecipeIngredient> ingredients;
  final bool isArchived;

  factory SubRecipe.fromMap(Map<String, Object?> m) {
    final decoded = jsonDecode(m['ingredients_json'] as String) as List<dynamic>;
    return SubRecipe(
      id: m['id'] as int?,
      name: m['name'] as String,
      outputUnit: m['output_unit'] as String,
      yieldQty: (m['yield_qty'] as num).toDouble(),
      trackPrepStock: (m['track_prep_stock'] as int) == 1,
      prepStock: (m['prep_stock'] as num).toDouble(),
      prepWac: (m['prep_wac'] as num).toDouble(),
      ingredients: decoded
          .map((e) => RecipeIngredient.fromJson(e as Map<String, dynamic>))
          .toList(),
      isArchived: (m['is_archived'] as int) == 1,
    );
  }

  Map<String, Object?> toMap() => {
        if (id != null) 'id': id,
        'name': name,
        'output_unit': outputUnit,
        'yield_qty': yieldQty,
        'track_prep_stock': trackPrepStock ? 1 : 0,
        'prep_stock': prepStock,
        'prep_wac': prepWac,
        'ingredients_json':
            jsonEncode(ingredients.map((e) => e.toJson()).toList()),
        'is_archived': isArchived ? 1 : 0,
      };
}

class MenuComponent {
  const MenuComponent({
    required this.refType,
    required this.refId,
    required this.qty,
    this.takeawayOnly = false,
  });

  final RefType refType;
  final int refId;
  final double qty;
  final bool takeawayOnly;

  factory MenuComponent.fromJson(Map<String, dynamic> j) => MenuComponent(
        refType: RefType.fromDb(j['refType'] as String),
        refId: (j['refId'] as num).toInt(),
        qty: (j['qty'] as num).toDouble(),
        takeawayOnly: (j['takeawayOnly'] as bool?) ?? false,
      );

  Map<String, dynamic> toJson() => {
        'refType': refType.db,
        'refId': refId,
        'qty': qty,
        'takeawayOnly': takeawayOnly,
      };
}

class MenuItem {
  const MenuItem({
    this.id,
    required this.name,
    required this.category,
    required this.price,
    required this.components,
    this.isArchived = false,
  });

  final int? id;
  final String name;
  final String category;
  final int price;
  final List<MenuComponent> components;
  final bool isArchived;

  factory MenuItem.fromMap(Map<String, Object?> m) {
    final decoded = jsonDecode(m['components_json'] as String) as List<dynamic>;
    return MenuItem(
      id: m['id'] as int?,
      name: m['name'] as String,
      category: m['category'] as String,
      price: m['price'] as int,
      components: decoded
          .map((e) => MenuComponent.fromJson(e as Map<String, dynamic>))
          .toList(),
      isArchived: (m['is_archived'] as int) == 1,
    );
  }

  Map<String, Object?> toMap() => {
        if (id != null) 'id': id,
        'name': name,
        'category': category,
        'price': price,
        'components_json':
            jsonEncode(components.map((e) => e.toJson()).toList()),
        'is_archived': isArchived ? 1 : 0,
      };
}

class CartLineInput {
  const CartLineInput({
    required this.menuItemId,
    required this.qty,
    required this.orderMode,
    this.note = '',
  });

  final int menuItemId;
  final int qty;
  final OrderMode orderMode;
  final String note;
}

class OrderRecord {
  const OrderRecord({
    required this.id,
    required this.orderNo,
    required this.createdAt,
    this.paidAt,
    this.paidSessionId,
    this.voidedAt,
    this.voidSessionId,
    this.voidReason,
    required this.tableTag,
    required this.defaultMode,
    required this.status,
    this.paymentMethod,
    required this.discount,
    required this.cashReceived,
    required this.totalRevenue,
    required this.totalHpp,
  });

  final int id;
  final String orderNo;
  final int createdAt;
  final int? paidAt;
  final int? paidSessionId;
  final int? voidedAt;
  final int? voidSessionId;
  final String? voidReason;
  final String tableTag;
  final OrderMode defaultMode;
  final OrderStatus status;
  final PaymentMethod? paymentMethod;
  final int discount;
  final int cashReceived;
  final int totalRevenue;
  final int totalHpp;

  int get cashChange =>
      paymentMethod == PaymentMethod.cash && cashReceived > totalRevenue
          ? cashReceived - totalRevenue
          : 0;

  int get grossProfit => totalRevenue - totalHpp;

  factory OrderRecord.fromMap(Map<String, Object?> m) => OrderRecord(
        id: m['id'] as int,
        orderNo: m['order_no'] as String,
        createdAt: m['created_at'] as int,
        paidAt: m['paid_at'] as int?,
        paidSessionId: m['paid_session_id'] as int?,
        voidedAt: m['voided_at'] as int?,
        voidSessionId: m['void_session_id'] as int?,
        voidReason: m['void_reason'] as String?,
        tableTag: (m['table_tag'] as String?) ?? '',
        defaultMode: OrderMode.fromDb(m['default_mode'] as String),
        status: OrderStatus.fromDb(m['status'] as String),
        paymentMethod: PaymentMethod.fromDb(m['payment_method'] as String?),
        discount: m['discount'] as int,
        cashReceived: m['cash_received'] as int,
        totalRevenue: m['total_revenue'] as int,
        totalHpp: m['total_hpp'] as int,
      );
}

class OrderItemRecord {
  const OrderItemRecord({
    required this.id,
    required this.orderId,
    required this.menuItemId,
    required this.menuName,
    required this.orderMode,
    required this.qty,
    required this.unitPrice,
    required this.unitHpp,
    required this.note,
    required this.isCanceled,
  });

  final int id;
  final int orderId;
  final int menuItemId;
  final String menuName;
  final OrderMode orderMode;
  final int qty;
  final int unitPrice;
  final int unitHpp;
  final String note;
  final bool isCanceled;

  int get lineSubtotal => qty * unitPrice;
  int get lineHpp => qty * unitHpp;

  factory OrderItemRecord.fromMap(Map<String, Object?> m) => OrderItemRecord(
        id: m['id'] as int,
        orderId: m['order_id'] as int,
        menuItemId: m['menu_item_id'] as int,
        menuName: m['menu_name'] as String,
        orderMode: OrderMode.fromDb(m['order_mode'] as String),
        qty: m['qty'] as int,
        unitPrice: m['unit_price'] as int,
        unitHpp: m['unit_hpp'] as int,
        note: (m['note'] as String?) ?? '',
        isCanceled: (m['is_canceled'] as int) == 1,
      );
}

class StockMovement {
  const StockMovement({
    required this.id,
    required this.createdAt,
    this.sessionId,
    required this.refType,
    required this.refId,
    required this.movementType,
    required this.qtyDelta,
    required this.unitCost,
    required this.totalCost,
    this.sourceId,
    this.fundingSource,
    required this.note,
  });

  final int id;
  final int createdAt;
  final int? sessionId;
  final RefType refType;
  final int refId;
  final MovementType movementType;
  final double qtyDelta;
  final double unitCost;
  final int totalCost;
  final int? sourceId;
  final FundingSource? fundingSource;
  final String note;

  factory StockMovement.fromMap(Map<String, Object?> m) => StockMovement(
        id: m['id'] as int,
        createdAt: m['created_at'] as int,
        sessionId: m['session_id'] as int?,
        refType: RefType.fromDb(m['ref_type'] as String),
        refId: m['ref_id'] as int,
        movementType: MovementType.fromDb(m['movement_type'] as String),
        qtyDelta: (m['qty_delta'] as num).toDouble(),
        unitCost: (m['unit_cost'] as num).toDouble(),
        totalCost: m['total_cost'] as int,
        sourceId: m['source_id'] as int?,
        fundingSource: m['funding_source'] == null
            ? null
            : FundingSource.fromDb(m['funding_source'] as String),
        note: (m['note'] as String?) ?? '',
      );
}

class StockMovementEntry {
  const StockMovementEntry({
    required this.movement,
    required this.itemName,
    required this.itemCategory,
    required this.baseUnit,
  });

  final StockMovement movement;
  final String itemName;
  final String itemCategory;
  final String baseUnit;
}

typedef PurchaseHistoryEntry = StockMovementEntry;

class CashSession {
  const CashSession({
    required this.id,
    required this.openedAt,
    this.closedAt,
    required this.openingCash,
    this.expectedCash,
    this.actualCash,
    this.qrisTotal,
    required this.note,
  });

  final int id;
  final int openedAt;
  final int? closedAt;
  final int openingCash;
  final int? expectedCash;
  final int? actualCash;
  final int? qrisTotal;
  final String note;

  bool get isOpen => closedAt == null;

  factory CashSession.fromMap(Map<String, Object?> m) => CashSession(
        id: m['id'] as int,
        openedAt: m['opened_at'] as int,
        closedAt: m['closed_at'] as int?,
        openingCash: m['opening_cash'] as int,
        expectedCash: m['expected_cash'] as int?,
        actualCash: m['actual_cash'] as int?,
        qrisTotal: m['qris_total'] as int?,
        note: (m['note'] as String?) ?? '',
      );
}

class ExpenseRecord {
  const ExpenseRecord({
    required this.id,
    this.sessionId,
    required this.createdAt,
    required this.category,
    required this.amount,
    required this.fundingSource,
    required this.note,
  });

  final int id;
  final int? sessionId;
  final int createdAt;
  final String category;
  final int amount;
  final FundingSource fundingSource;
  final String note;

  factory ExpenseRecord.fromMap(Map<String, Object?> m) => ExpenseRecord(
        id: m['id'] as int,
        sessionId: m['session_id'] as int?,
        createdAt: m['created_at'] as int,
        category: m['category'] as String,
        amount: m['amount'] as int,
        fundingSource: FundingSource.fromDb(m['funding_source'] as String),
        note: (m['note'] as String?) ?? '',
      );
}

class ShiftSummary {
  const ShiftSummary({
    required this.session,
    required this.openBillsCount,
    required this.cashSales,
    required this.cashRefunds,
    required this.qrisNetSales,
    required this.cashDrawerPurchases,
    required this.cashDrawerOpex,
    this.shiftExpenses = const [],
  });

  final CashSession session;
  final int openBillsCount;
  final int cashSales;
  final int cashRefunds;
  final int qrisNetSales;
  final int cashDrawerPurchases;
  final int cashDrawerOpex;
  final List<ExpenseRecord> shiftExpenses;

  int get expectedCash =>
      session.openingCash +
      cashSales -
      cashRefunds -
      cashDrawerPurchases -
      cashDrawerOpex;

  int get totalShiftOpex =>
      shiftExpenses.fold(0, (sum, e) => sum + e.amount);
}

class MenuItemRecap {
  const MenuItemRecap({
    required this.menuItemId,
    required this.menuName,
    required this.qtySold,
    required this.grossRevenue,
    required this.totalHpp,
  });

  final int menuItemId;
  final String menuName;
  final int qtySold;
  final int grossRevenue;
  final int totalHpp;

  int get grossProfit => grossRevenue - totalHpp;
}

class SalesTrendPoint {
  const SalesTrendPoint({
    required this.label,
    required this.revenue,
    required this.profit,
  });

  final String label;
  final int revenue;
  final int profit;
}

class SalesRecap {
  const SalesRecap({
    required this.orderCount,
    required this.grossRevenue,
    required this.totalDiscount,
    required this.netRevenue,
    required this.cashRevenue,
    required this.qrisRevenue,
    required this.totalHpp,
    required this.warehouseSpend,
    required this.opexTotal,
    required this.wasteCost,
    required this.itemRecaps,
    required this.lowStockItems,
  });

  final int orderCount;
  final int grossRevenue;
  final int totalDiscount;
  final int netRevenue;
  final int cashRevenue;
  final int qrisRevenue;
  final int totalHpp;
  final int warehouseSpend;
  final int opexTotal;
  final int wasteCost;
  final List<MenuItemRecap> itemRecaps;
  final List<WarehouseItem> lowStockItems;

  int get grossProfit => netRevenue - totalHpp;
  double get grossMarginPct =>
      netRevenue <= 0 ? 0 : (grossProfit / netRevenue) * 100;
  int get netCash => netRevenue - warehouseSpend - opexTotal;
}

class DailySalesRecap {
  const DailySalesRecap({
    required this.dayStartMs,
    required this.orderCount,
    required this.grossRevenue,
    required this.totalDiscount,
    required this.netRevenue,
    required this.cashRevenue,
    required this.qrisRevenue,
    required this.totalHpp,
    required this.warehouseSpend,
    required this.opexTotal,
    required this.wasteCost,
  });

  final int dayStartMs;
  final int orderCount;
  final int grossRevenue;
  final int totalDiscount;
  final int netRevenue;
  final int cashRevenue;
  final int qrisRevenue;
  final int totalHpp;
  final int warehouseSpend;
  final int opexTotal;
  final int wasteCost;

  int get dayEndMs {
    final d = DateTime.fromMillisecondsSinceEpoch(dayStartMs);
    return DateTime(d.year, d.month, d.day, 23, 59, 59, 999)
        .millisecondsSinceEpoch;
  }

  int get grossProfit => netRevenue - totalHpp;
  double get grossMarginPct =>
      netRevenue <= 0 ? 0 : (grossProfit / netRevenue) * 100;
  int get netCash => netRevenue - warehouseSpend - opexTotal;
}

enum LedgerEntryType {
  sale('sale'),
  purchase('purchase'),
  opex('opex'),
  waste('waste');

  const LedgerEntryType(this.db);
  final String db;

  static LedgerEntryType fromDb(String v) => switch (v) {
        'sale' => LedgerEntryType.sale,
        'purchase' => LedgerEntryType.purchase,
        'opex' => LedgerEntryType.opex,
        _ => LedgerEntryType.waste,
      };
}

class LedgerEntry {
  const LedgerEntry({
    required this.sourceName,
    required this.isLocal,
    required this.entryType,
    required this.createdAt,
    required this.title,
    this.subtitle = '',
    this.paymentMethod,
    this.fundingSource,
    this.revenue = 0,
    this.hpp = 0,
    this.discount = 0,
    this.expense = 0,
    this.waste = 0,
  });

  final String sourceName;
  final bool isLocal;
  final LedgerEntryType entryType;
  final int createdAt;
  final String title;
  final String subtitle;
  final PaymentMethod? paymentMethod;
  final FundingSource? fundingSource;
  final int revenue;
  final int hpp;
  final int discount;
  final int expense;
  final int waste;

  int get signedAmount => switch (entryType) {
        LedgerEntryType.sale => revenue,
        LedgerEntryType.purchase || LedgerEntryType.opex => -expense,
        LedgerEntryType.waste => -waste,
      };
}

class LedgerSummary {
  const LedgerSummary({
    required this.sourceName,
    required this.isLocal,
    this.importedAt,
    required this.saleCount,
    required this.netRevenue,
    required this.cashRevenue,
    required this.qrisRevenue,
    required this.totalHpp,
    required this.totalDiscount,
    required this.purchaseSpend,
    required this.opexTotal,
    required this.wasteCost,
  });

  final String sourceName;
  final bool isLocal;
  final int? importedAt;
  final int saleCount;
  final int netRevenue;
  final int cashRevenue;
  final int qrisRevenue;
  final int totalHpp;
  final int totalDiscount;
  final int purchaseSpend;
  final int opexTotal;
  final int wasteCost;

  int get grossProfit => netRevenue - totalHpp;
  int get totalOutflow => purchaseSpend + opexTotal;
  int get netCash => netRevenue - purchaseSpend - opexTotal;

  static LedgerSummary fromEntries({
    required String sourceName,
    required bool isLocal,
    int? importedAt,
    required Iterable<LedgerEntry> entries,
  }) {
    var saleCount = 0;
    var netRevenue = 0;
    var cashRevenue = 0;
    var qrisRevenue = 0;
    var totalHpp = 0;
    var totalDiscount = 0;
    var purchaseSpend = 0;
    var opexTotal = 0;
    var wasteCost = 0;

    for (final e in entries) {
      switch (e.entryType) {
        case LedgerEntryType.sale:
          saleCount++;
          netRevenue += e.revenue;
          if (e.paymentMethod == PaymentMethod.cash) {
            cashRevenue += e.revenue;
          } else if (e.paymentMethod == PaymentMethod.qris) {
            qrisRevenue += e.revenue;
          }
          totalHpp += e.hpp;
          totalDiscount += e.discount;
        case LedgerEntryType.purchase:
          purchaseSpend += e.expense;
        case LedgerEntryType.opex:
          opexTotal += e.expense;
        case LedgerEntryType.waste:
          wasteCost += e.waste;
      }
    }

    return LedgerSummary(
      sourceName: sourceName,
      isLocal: isLocal,
      importedAt: importedAt,
      saleCount: saleCount,
      netRevenue: netRevenue,
      cashRevenue: cashRevenue,
      qrisRevenue: qrisRevenue,
      totalHpp: totalHpp,
      totalDiscount: totalDiscount,
      purchaseSpend: purchaseSpend,
      opexTotal: opexTotal,
      wasteCost: wasteCost,
    );
  }

  static LedgerSummary combine(List<LedgerSummary> parts) {
    var saleCount = 0;
    var netRevenue = 0;
    var cashRevenue = 0;
    var qrisRevenue = 0;
    var totalHpp = 0;
    var totalDiscount = 0;
    var purchaseSpend = 0;
    var opexTotal = 0;
    var wasteCost = 0;
    for (final s in parts) {
      saleCount += s.saleCount;
      netRevenue += s.netRevenue;
      cashRevenue += s.cashRevenue;
      qrisRevenue += s.qrisRevenue;
      totalHpp += s.totalHpp;
      totalDiscount += s.totalDiscount;
      purchaseSpend += s.purchaseSpend;
      opexTotal += s.opexTotal;
      wasteCost += s.wasteCost;
    }
    return LedgerSummary(
      sourceName: 'Total Gabungan',
      isLocal: false,
      saleCount: saleCount,
      netRevenue: netRevenue,
      cashRevenue: cashRevenue,
      qrisRevenue: qrisRevenue,
      totalHpp: totalHpp,
      totalDiscount: totalDiscount,
      purchaseSpend: purchaseSpend,
      opexTotal: opexTotal,
      wasteCost: wasteCost,
    );
  }
}

class CombinedLedgerData {
  const CombinedLedgerData({
    required this.localSummary,
    required this.importedSummaries,
    required this.totalSummary,
    required this.entries,
  });

  final LedgerSummary localSummary;
  final List<LedgerSummary> importedSummaries;
  final LedgerSummary totalSummary;
  final List<LedgerEntry> entries;
}
