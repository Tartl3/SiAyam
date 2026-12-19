import 'package:siayam/data/app_db.dart';
import 'package:siayam/data/models.dart';

/// Minimal L0/L1/L2 fixture for engine & widget tests only.
Future<void> seedTestFixture(AppDb db, {int? nowMs}) async {
  final ayamId = await db.saveWarehouseItem(const WarehouseItem(
    name: 'Ayam Marinasi',
    category: 'Protein',
    purchaseUnit: 'ekor',
    baseUnit: 'ptg',
    conversion: 8,
  ));
  final berasId = await db.saveWarehouseItem(const WarehouseItem(
    name: 'Beras',
    category: 'Dry/Oil/Gas',
    purchaseUnit: 'karung',
    baseUnit: 'g',
    conversion: 25000,
  ));
  final cabaiMerahId = await db.saveWarehouseItem(const WarehouseItem(
    name: 'Cabai Merah & Bumbu',
    category: 'Produce/Bumbu',
    purchaseUnit: 'kg',
    baseUnit: 'g',
    conversion: 1000,
    yieldPct: 85,
  ));
  final cabaiIjoId = await db.saveWarehouseItem(const WarehouseItem(
    name: 'Cabai Ijo & Bumbu',
    category: 'Produce/Bumbu',
    purchaseUnit: 'kg',
    baseUnit: 'g',
    conversion: 1000,
    yieldPct: 85,
  ));
  final boxId = await db.saveWarehouseItem(const WarehouseItem(
    name: 'Styrofoam Box',
    category: 'Packaging',
    purchaseUnit: 'pack',
    baseUnit: 'pcs',
    conversion: 100,
  ));
  final plastikId = await db.saveWarehouseItem(const WarehouseItem(
    name: 'Kantong Plastik',
    category: 'Packaging',
    purchaseUnit: 'pack',
    baseUnit: 'pcs',
    conversion: 100,
  ));

  for (final p in [
    (ayamId, 10.0, 360000),
    (berasId, 1.0, 350000),
    (cabaiMerahId, 2.0, 110000),
    (cabaiIjoId, 2.0, 96000),
    (boxId, 2.0, 70000),
    (plastikId, 2.0, 24000),
  ]) {
    await db.recordPurchase(
      l0Id: p.$1,
      purchaseQty: p.$2,
      totalCost: p.$3,
      fundingSource: FundingSource.kasOwner,
      nowMs: nowMs,
    );
  }

  final ayamGorengId = await db.saveSubRecipe(SubRecipe(
    name: 'Ayam Goreng Tepung',
    outputUnit: 'ptg',
    yieldQty: 8,
    trackPrepStock: true,
    ingredients: [RecipeIngredient(l0Id: ayamId, qtyBase: 8)],
  ));
  final sambalMerahId = await db.saveSubRecipe(SubRecipe(
    name: 'Sambal Merah',
    outputUnit: 'porsi',
    yieldQty: 20,
    trackPrepStock: true,
    ingredients: [RecipeIngredient(l0Id: cabaiMerahId, qtyBase: 300)],
  ));
  final sambalIjoId = await db.saveSubRecipe(SubRecipe(
    name: 'Sambal Ijo',
    outputUnit: 'porsi',
    yieldQty: 20,
    trackPrepStock: true,
    ingredients: [RecipeIngredient(l0Id: cabaiIjoId, qtyBase: 300)],
  ));
  final nasiPutihId = await db.saveSubRecipe(SubRecipe(
    name: 'Nasi Putih',
    outputUnit: 'porsi',
    yieldQty: 10,
    trackPrepStock: false,
    ingredients: [RecipeIngredient(l0Id: berasId, qtyBase: 800)],
  ));

  await db.cookBatch(subRecipeId: ayamGorengId, batchMultiplier: 2, nowMs: nowMs);
  await db.cookBatch(subRecipeId: sambalMerahId, nowMs: nowMs);
  await db.cookBatch(subRecipeId: sambalIjoId, nowMs: nowMs);

  await db.saveMenuItem(MenuItem(
    name: 'Paket Original',
    category: 'Paket',
    price: 15000,
    components: [
      MenuComponent(refType: RefType.l1, refId: ayamGorengId, qty: 1),
      MenuComponent(refType: RefType.l1, refId: nasiPutihId, qty: 1),
      MenuComponent(refType: RefType.l1, refId: sambalMerahId, qty: 1),
      MenuComponent(
          refType: RefType.l0, refId: boxId, qty: 1, takeawayOnly: true),
      MenuComponent(
          refType: RefType.l0, refId: plastikId, qty: 1, takeawayOnly: true),
    ],
  ));
  await db.saveMenuItem(MenuItem(
    name: 'Sambal Ijo',
    category: 'Add-On',
    price: 3000,
    components: [
      MenuComponent(refType: RefType.l1, refId: sambalIjoId, qty: 1),
    ],
  ));
}
