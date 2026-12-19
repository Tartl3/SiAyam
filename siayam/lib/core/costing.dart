import '../data/models.dart';

class StockDeduction {
  const StockDeduction({
    required this.refType,
    required this.refId,
    required this.qty,
    required this.unitCost,
  });

  final RefType refType;
  final int refId;
  final double qty;
  final double unitCost;
}

double calcAddedUsableBase({
  required double purchaseQty,
  required double conversion,
  required double yieldPct,
}) {
  if (purchaseQty <= 0) {
    throw ArgumentError.value(purchaseQty, 'purchaseQty', 'Must be > 0');
  }
  if (conversion <= 0) {
    throw ArgumentError.value(conversion, 'conversion', 'Must be > 0');
  }
  if (yieldPct <= 0 || yieldPct > 100) {
    throw ArgumentError.value(yieldPct, 'yieldPct', 'Must be in (0, 100]');
  }
  return purchaseQty * conversion * (yieldPct / 100.0);
}

/// Safe Weighted Average Cost merge.
/// When [currentStockBase] <= 0 (empty or negative due to late purchase logging),
/// resets WAC directly to the new purchase's effective unit cost.
double calcSafeWac({
  required double currentStockBase,
  required double currentWac,
  required double addedBase,
  required int totalPurchaseCost,
}) {
  if (addedBase <= 0) {
    throw ArgumentError.value(addedBase, 'addedBase', 'Must be > 0');
  }
  if (totalPurchaseCost < 0) {
    throw ArgumentError.value(
        totalPurchaseCost, 'totalPurchaseCost', 'Must be >= 0');
  }
  if (currentStockBase <= 0) {
    return totalPurchaseCost / addedBase;
  }
  return ((currentStockBase * currentWac) + totalPurchaseCost) /
      (currentStockBase + addedBase);
}

double calcSubRecipeTheoreticalUnitCost(
  SubRecipe recipe,
  Map<int, WarehouseItem> l0Map,
) {
  if (recipe.yieldQty <= 0) return 0;
  var batchCost = 0.0;
  for (final ing in recipe.ingredients) {
    final l0 = l0Map[ing.l0Id];
    if (l0 != null) {
      batchCost += ing.qtyBase * l0.wacBaseCost;
    }
  }
  return batchCost / recipe.yieldQty;
}

double calcSubRecipeUnitCost(
  SubRecipe recipe,
  Map<int, WarehouseItem> l0Map,
) {
  if (recipe.trackPrepStock && recipe.prepStock > 0 && recipe.prepWac > 0) {
    return recipe.prepWac;
  }
  return calcSubRecipeTheoreticalUnitCost(recipe, l0Map);
}

/// Expands a single [menu] sale of [orderQty] portions into exact stock
/// deductions (either L1 prep stock if `trackPrepStock == true`, or exploded
/// L0 raw materials otherwise).
List<StockDeduction> expandMenuDeductions(
  MenuItem menu, {
  required int orderQty,
  required OrderMode mode,
  required Map<int, WarehouseItem> l0Map,
  required Map<int, SubRecipe> l1Map,
}) {
  if (orderQty <= 0) {
    throw ArgumentError.value(orderQty, 'orderQty', 'Must be > 0');
  }
  final out = <StockDeduction>[];
  for (final c in menu.components) {
    if (c.takeawayOnly && mode != OrderMode.takeaway) continue;
    final compQty = c.qty * orderQty;
    if (compQty <= 0) continue;

    if (c.refType == RefType.l0) {
      final l0 = l0Map[c.refId];
      if (l0 == null) continue;
      out.add(StockDeduction(
        refType: RefType.l0,
        refId: c.refId,
        qty: compQty,
        unitCost: l0.wacBaseCost,
      ));
    } else {
      final l1 = l1Map[c.refId];
      if (l1 == null || l1.yieldQty <= 0) continue;
      if (l1.trackPrepStock) {
        out.add(StockDeduction(
          refType: RefType.l1,
          refId: c.refId,
          qty: compQty,
          unitCost: calcSubRecipeUnitCost(l1, l0Map),
        ));
      } else {
        // Auto-explode virtual L1 directly into L0 raw materials so kitchen
        // doesn't need to tap "Masak +Batch" for every sub-recipe.
        final factor = compQty / l1.yieldQty;
        for (final ing in l1.ingredients) {
          final l0 = l0Map[ing.l0Id];
          if (l0 == null) continue;
          final rawQty = ing.qtyBase * factor;
          if (rawQty <= 0) continue;
          out.add(StockDeduction(
            refType: RefType.l0,
            refId: ing.l0Id,
            qty: rawQty,
            unitCost: l0.wacBaseCost,
          ));
        }
      }
    }
  }
  return out;
}

int calcMenuUnitHpp(
  MenuItem menu, {
  required OrderMode mode,
  required Map<int, WarehouseItem> l0Map,
  required Map<int, SubRecipe> l1Map,
}) {
  final deductions = expandMenuDeductions(
    menu,
    orderQty: 1,
    mode: mode,
    l0Map: l0Map,
    l1Map: l1Map,
  );
  var total = 0.0;
  for (final d in deductions) {
    total += d.qty * d.unitCost;
  }
  return total.round();
}
