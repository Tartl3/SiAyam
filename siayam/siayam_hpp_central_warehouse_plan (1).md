# SiAyam — Lean Warehouse, HPP & Sales Recap POS (Flutter V1 Spec)

**Single-Device Android Tablet, Offline-First SQLite Architecture: L0 Warehouse → L1 Prep → L2 POS Sales Recap & Shift Closing**

---

## 1. Scope & Guiding Principles

**SiAyam** is an offline-first **Flutter + SQLite** app running on **one Android tablet or phone** at the counter (responsive split-pane on tablet, compact layout on phone). On first launch, the operator chooses a device mode (**Outlet** or **Kitchen Center**, persisted in `app_settings.app_mode` and switchable anytime in `Pengaturan`):
1. **Outlet Mode:** Fast **POS & Open Bill** flow, **Sales Recap** & **Cash Drawer Closing**, and a simplified **`Stok`** tab (simple item name + qty + unit for daily items like raw chicken, box sambal, etc., plus simple Name/Category/Price menus without heavy warehouse recipes).
2. **Kitchen Center Mode:** Full **L0 Warehouse** (purchase-unit conversion, shrinkage yield, WAC, shopping history), **L1 Prep Sub-Recipes** (auto-explode or optional batch-tracked), **L2 POS Menu** (Dine-In vs. Takeaway packaging HPP), plus full **Kasir**, **Rekap**, and **Gabungan**.
3. **Both Modes:** Simplified **Kasir** cards (category, menu name, price only), **percentage discounts (`0–100%`)**, **Shift OPEX list** inside `Tutup Kasir`, **1-tap WhatsApp Daily Report**, safe `.db` **Backup/Restore**, and cross-device **Excel (`Gabungan`)** ledger sync.

### Deliberate V1 Constraints (Ponytail Ceilings)
| Deliberate Cut | Ceiling | Upgrade Path Later |
| :--- | :--- | :--- |
| Single device, local SQLite (`sqflite`) | No live multi-device sync | Add sync log / backend (e.g., Supabase) keyed by UUIDs |
| Outlet simplified stock reuses `warehouse_items` (`conversion=1, yield=100, wac=0`) | No central-kitchen transfer ledger | Split into a dedicated `stock_transfers` table if inter-branch sync is ever added |
| Walk-in Dine-In & Takeaway only | No GoFood/GrabFood price tiers or MDR | Add `channel` + `commission_pct` on `orders` & price map on `menu_items` |
| Clipboard receipt (`Salin Struk`) & WA report | No thermal printer | Plug in ESC/POS Bluetooth printer using existing receipt formatter |
| Strict 2-level recipes (`L0 → L1 → L2`) | L1 cannot nest inside another L1 | Flatten L0 inputs for now; add `refType` to L1 ingredients if ever needed |
| Native Flutter `CustomPaint` line chart + ranked bars (no chart library) | No interactive touch tooltips or pinch-zoom | Swap line chart widget for `fl_chart` if interactive hover inspection is ever needed |
| Single payment method per order (`Cash` / `QRIS`) | No split tender | Add `order_payments` table if split payments become frequent |
| No PIN / auth lock (single-operator device) | Anyone using the device can access HPP, Void, and Backup | Add PIN/roles if multi-staff access control is needed |
| `PAID` orders are immutable | Fix errors via `Void` + re-ring | Keep immutable for clean cash/stock audit trail |
| Warehouse Shopping History queries `stock_movements` directly (200-row cap) | No separate purchase header/receipt table or pagination | Add cursor paging + `(movement_type, created_at)` index or `purchases` header table if multi-item supplier invoices are needed |
| Cross-device Excel sync replaces imported snapshot per `source_name` (list view capped at 300 rows; summaries sum 100%) | Manual `.xlsx` file exchange; two devices must use distinct source names on import | Add UUID-keyed row merge or cloud sync backend if automatic real-time multi-outlet sync is needed |

---

## 2. Operational Flow

```text
[FIRST-LAUNCH DEVICE MODE CHOOSER]
  ├── Outlet         -> Tabs: Kasir, Rekap, Stok (simple Stock + simple Menu + Pengaturan), Gabungan
  └── Kitchen Center -> Tabs: Kasir, Rekap, Gudang (L0 + L1 + L2 + Riwayat + Pengaturan), Gabungan
         │
         ▼
[OUTLET: SIMPLE STOCK & MENU]              [KITCHEN CENTER: L0 -> L1 -> L2]
  ├── Simple stock list (Name, Qty, Unit)    ├── L0: Custom purchase unit -> base unit, Yield %, Safe WAC
  │   with -1 / +1 / Update (+/-/Set)        ├── L1: Auto-explode to L0 or optional "Masak +Batch"
  └── Simple menu (Name, Category, Price)    └── L2: Menu linked to L0/L1 + Takeaway-Only packaging
         │                                          │
         └────────────────────┬─────────────────────┘
                              ▼
[POS CASHIER & OPEN BILLS]
  ├── Clean menu grid (Category, Menu Name, Price only)
  ├── Fast Cash / QRIS checkout OR Open Bill (Bayar Nanti) with +Item / -Item
  ├── Order-level percentage discount (0-100%) + per-item Dine-In / Takeaway toggle
  └── Non-blocking stock deduction linked to order_item_id for exact Void / -Item reversal
         │
         ▼
[RECAP, CASH DRAWER & REPORTS]
  ├── Auto-opened Shift (editable Modal Awal, OPEX, Expected vs. Actual Cash on Tutup Kasir)
  ├── Tutup Kasir displays full Shift OPEX list (Kas Kasir & Kas Owner) + quick "+ OPEX" entry
  ├── Multi-timeframe Sales Recap (Hari / Minggu / Bulan / Tahun) queried live from SQLite
  └── Sales Trend Line Graph + Ranked Menu Breakdown + 1-Tap WA Report + Backup & Excel Gabungan
```

---

## 3. Module Specifications

### Module 0: First-Time Device Mode (`Outlet` vs. `Kitchen Center`)
* **First-Launch Chooser:** When `app_mode` is not set in `app_settings`, the app presents a clean two-card selector (**Outlet** vs. **Kitchen Center**) before entering the shell.
* **Switchable Anytime:** Current mode is shown in **Pengaturan** (`Mode Perangkat`) with a `Ganti` button.
* **Outlet Mode (`Stok` Tab):** Replaces the 5-tab `Gudang` screen with 3 simple sub-tabs:
  * **`Stok`:** Simple stock list (`Nama Item`, `Jumlah Stok`, `Satuan` — e.g. Ayam Mentah `ekor`, Box Sambal `box`) backed by `warehouse_items` (`conversion = 1`, `yield_pct = 100`, `wac_base_cost = 0`). Each card has quick `-1` / `+1` buttons, an `Update` dialog (`+ Tambah` / `- Kurangi` / `Set Total`), and tap-to-edit/delete. No storage conversion, yield %, WAC, or Prep L1 clutter.
  * **`Menu`:** Simple menu manager requiring only `Nama Menu`, `Kategori`, and `Harga Jual (Rp)` (`components: []`, no recipes required).
  * **`Pengaturan`:** Store name, Mode Perangkat switcher, Backup/Restore `.db`.
* **Kitchen Center Mode (`Gudang` Tab):** Retains the full 5 sub-tabs (`Bahan L0`, `Prep L1`, `Menu L2`, `Riwayat`, `Pengaturan`) alongside `Kasir`, `Rekap`, and `Gabungan`.

### Module 1: Warehouse Master (Level 0 — Kitchen Center)
* **Custom Raw Material Master:** Name, category (`Protein`, `Produce/Bumbu`, `Dry/Oil/Gas`, `Packaging`), `purchase_unit`, `base_unit` (`g`, `ml`, `pcs`), `conversion` (`> 0`), `yield_pct` (`(0, 100]`), `min_alert` (`>= 0`, in base units), and `is_archived` (soft-delete only so historical orders never break).
* **Effective Base Cost & Safe WAC Update:**
  $$\text{Added Usable Base} = \text{Purchase Qty} \times \text{Conversion} \times \frac{\text{Yield \%}}{100}$$
  $$\text{Effective Unit Cost} = \frac{\text{Total Purchase Price}}{\text{Added Usable Base}}$$
  * **WAC Merge Rule (Safe Edge Cases):**
    * If `currentStockBase > 0`:
      $$\text{newWac} = \frac{(\text{currentStockBase} \times \text{oldWac}) + \text{Total Purchase Price}}{\text{currentStockBase} + \text{Added Usable Base}}$$
    * If `currentStockBase <= 0` (stock was empty or negative because purchase was logged late):
      $$\text{newWac} = \text{Effective Unit Cost}$$
* **Purchase Logger (`Catat Belanja Gudang`):**
  * Records `l0Id`, `purchaseQty` (`> 0`), `totalCost` (`>= 0`), `fundingSource` (`kas_kasir` | `kas_owner`), `sessionId` (when funded from `kas_kasir`), and `note`.
  * Atomically updates `stock_base` & `wac_base_cost` and inserts a `purchase` row into `stock_movements`.
  * Recent purchase prices (`L0 Price Watch` + `% change`) are displayed directly inside each L0 item's detail sheet.
* **Shopping History (`Riwayat Belanja Gudang`):**
  * Dedicated `Riwayat` tab inside Gudang querying `stock_movements` (`ref_type = 'l0'`, `movement_type = 'purchase'`) joined with `warehouse_items` (including archived items so past spend stays intact).
  * Filterable by search (raw material name or supplier/market note), period (`Hari Ini`, `7 Hari`, `Bulan Ini`, `Semua Waktu`), and funding source (`Kas Kasir` / `Kas Owner`).
  * Displays live filtered count, total spend, and `Kas Kasir` vs. `Kas Owner` breakdown; tapping an active item opens its L0 detail sheet (`Price Watch` / Opname / Edit).
* **Stock Opname & Waste/Spoilage:**
  * **Opname:** Enter actual physical stock; system computes `qty_delta = actual - theoretical` and logs an `opname` movement.
  * **Waste / Spoilage:** Log burned, expired, or spilled L0/L1 stock (`waste` movement) at current WAC so leftover prep hits waste cost instead of inflating profit.

### Module 2: Prep Sub-Recipes & Menu Trees (Level 1 & Level 2)
* **Level 1 Sub-Recipes (`sub_recipes`):**
  * Combines L0 ingredients (`[{l0Id, qtyBase}]`) with `output_unit` (`porsi`, `pcs`, `pouch`), `yield_qty` (`> 0`), and `track_prep_stock` (`0` = auto-explode to L0 on sale; `1` = track `prep_stock` & `prep_wac` via `Masak +Batch`).
  * **Live Unit Cost:**
    * When `track_prep_stock == 1` and `prep_stock > 0`: uses locked `prep_wac`.
    * Otherwise: computes live theoretical cost `SUM(l0.wac_base_cost * qtyBase) / yield_qty`.
  * **`Masak +Batch` (for `track_prep_stock == 1`):** Atomically deducts L0 ingredients (`batch_out`), increments `prep_stock` (`batch_in`), and updates `prep_wac` using the safe WAC rule.
* **Level 2 POS Menu (`menu_items`):**
  * Fields: `name`, `category`, `price` (`INTEGER`, `>= 0`), `is_archived`, and `components_json` (`[{refType: 'l0' | 'l1', refId, qty, takeawayOnly}]`).
  * Live HPP preview (rounded to `INTEGER Rp`) for both **Dine-In** (`takeawayOnly == false`) and **Takeaway** (all components).
* **Non-Blocking Deduction Rule:**
  * Checkout **never blocks** when stock reaches `0` (negative stock is allowed and reconciled via purchase / `Masak +Batch` / Opname).
  * For each L2 component on sale:
    * `refType == 'l0'` → deducts `l0.stock_base` directly.
    * `refType == 'l1'` & `track_prep_stock == 1` → deducts `l1.prep_stock`.
    * `refType == 'l1'` & `track_prep_stock == 0` → auto-explodes into L0 ingredients (`qty * (ing.qtyBase / l1.yield_qty)`) and deducts `l0.stock_base` directly.
  * Every deduction is recorded in `stock_movements` with `movement_type = 'sale'` and `source_id = order_item_id`.

### Module 3: POS Cashier, Open Bills & Order History
* **Fast Checkout (Responsive Tablet Split View / Compact Phone View):**
  * Left: category chips + clean one-tap menu grid showing **category, menu name, and price only** (no HPP/margin clutter on cashier cards). Right: live cart + mode toggle (`Dine-In` / `Takeaway`) + payment panel.
  * **Per-item mode override** (mixed dine-in + bungkus in one order), optional item note, and **order-level percentage discount (`0–100%`)** with live Rupiah deduction preview (stored as computed `INTEGER` Rp on `orders.discount` so all recaps/ledgers stay exact).
  * Payment: `Cash` (`Pas`, `20k`, `50k`, `100k` shortcuts + instant change) or `QRIS`.
* **Open Bills (`Bayar Nanti`):**
  * Saves order with `table_tag` and `status = 'OPEN'`; deducts stock immediately.
  * **`+ Item`**: appends a new `order_items` row + `sale` movements and recalculates order totals.
  * **`- Item`**: sets `is_canceled = 1` on that `order_item` and inserts inverse `void_restore` movements matching its `source_id = order_item_id`.
  * **`Bayar`**: supports percentage discount (`0–100%`), sets `status = 'PAID'`, `paid_at`, `paid_session_id`, `payment_method`, and `cash_received`.
* **Order History (`Riwayat Pesanan`):**
  * Search by `order_no`, `table_tag`, or item name; filter by status (`PAID`, `OPEN`, `VOID`), payment (`Cash`, `QRIS`), and period (`Hari Ini`, `Minggu Ini`, `Bulan Ini`, `Tahun Ini`).
  * **Order Detail Modal:** Itemized breakdown, notes, discount, locked HPP & gross profit, **`Salin Struk`** clipboard copy, and **`Void / Refund (+Stok)`**.
  * **Exact Void Reversal (No Double-Restore):**
    * Sets `status = 'VOID'`, `voided_at`, `void_session_id`, `void_reason`.
    * Queries `order_items WHERE order_id = :id AND is_canceled = 0`, marks them canceled, and inserts exact inverse `void_restore` movements for their `sale` movements.
    * `PAID` orders are otherwise immutable.

### Module 4: Shift Closing, Sales Recap & Reports
* **Frictionless Cash Drawer Shift:**
  * No mandatory modal before first sale—first sale/expense auto-opens an active `cash_sessions` row with `opening_cash = 0` (editable anytime via **`Modal Awal`** before closing).
  * **OPEX Logger (`Catat Biaya`):** Non-warehouse ad-hoc expenses (gas/oil overhead, listrik, es batu, gaji harian, kasbon) with `funding_source` (`kas_kasir` | `kas_owner`), automatically tagged to the active shift's `session_id` (while only `kas_kasir` deducts from the physical cash drawer).
  * **Close Shift (`Tutup Kasir`) with Live Shift OPEX List:**
    * Warns if any `OPEN` bills remain unpaid.
    * Displays **`Daftar OPEX Shift`** listing every OPEX expense (`Kas Kasir` and `Kas Owner`) recorded during the active shift with total, plus an inline **`+ OPEX`** button to log missing expenses right before closing (live-updating both the OPEX list and `Estimasi Kas Laci`).
    * Cash math (explicit & leak-proof):
      * `cashSales` = `SUM(total_revenue)` of orders paid in Cash during this session (`paid_session_id = S` AND `payment_method = 'cash'` AND `status IN ('PAID', 'VOID')`)
      * `cashRefunds` = `SUM(total_revenue)` of **Cash-paid** orders voided during this session (`void_session_id = S` AND `payment_method = 'cash'` AND `paid_at IS NOT NULL`) — safely handles both same-session voids and next-day cash refunds out of today's drawer, while ignoring voided `OPEN` or `QRIS` orders.
      * `expectedCash = openingCash + cashSales - cashRefunds - cashDrawerPurchases - cashDrawerOpex`
    * Cashier enters `actual_cash`; variance (`actual - expected`) and `qris_total` are stored atomically on close.
* **Live Multi-Timeframe Recap (`Hari` | `Minggu` | `Bulan` | `Tahun`):**
  * Queried directly from SQLite—**no archive table**:
    * Revenue/HPP/Discount: `orders WHERE status = 'PAID' AND paid_at BETWEEN start AND end`.
    * Warehouse Spend & Waste: `stock_movements WHERE created_at BETWEEN start AND end`.
    * OPEX: `expenses WHERE created_at BETWEEN start AND end`.
  * **Sales & Profit Trend Line Graph (`Grafik Tren Penjualan`):** Native Flutter `CustomPaint` dual-series line chart (`Omzet Bersih` + `Gross Profit`) bucketed by hour (`Hari Ini`), weekday (`Minggu Ini`), day-of-month (`Bulan Ini`), or month (`Tahun`), queried live from `PAID` orders.
  * **Ranked Menu Item Breakdown:** Aggregated from `order_items` joined with `PAID` orders (`is_canceled = 0`). Uses native Flutter proportion bars (`FractionallySizedBox`) switchable by **Qty**, **Omzet Kotor (pre-discount)**, and **Gross Profit**, with order-level discounts shown in the KPI header so totals clearly reconcile.
  * **1-Tap `Copy Laporan WA`:** Formatted WhatsApp closing summary (date, Omzet Cash vs. QRIS, Discount, Gross Profit, Belanja Gudang, OPEX, Cash Drawer reconciliation, Top 5 items, Low-Stock alerts).

### Module 5: Safe Backup & Cross-Device Excel Ledger (`Gabungan`)
* **Clean Start:** Fresh installs start with an empty database (no auto-seeded fake items) and prompt for `Outlet` vs. `Kitchen Center`.
* **Safe SQLite `.db` Backup & Restore:**
  * **Backup:** Run `PRAGMA wal_checkpoint(TRUNCATE)` -> copy `.db` file -> share via `share_plus`.
  * **Restore:** Pick file via `file_picker` -> validate SQLite header (`SQLite format 3\0`) & `PRAGMA user_version` (`1..schemaVersion`) -> close DB -> delete stale `-wal`/`-shm` -> replace `.db` -> reopen DB (auto-migrates older backups on open).
* **Cross-Device Excel Export/Import & Combined Ledger (`Gabungan` Tab):**
  * **Export Excel (`.xlsx`):** Generates a 4-sheet workbook (`Ringkasan`, `Penjualan`, `Belanja`, `Biaya`) from this device's local ledger for the selected period and shares via `share_plus`.
  * **Import Excel (`.xlsx`):** Picks a `.xlsx` exported from another device via `file_picker`, validates SiAyam sheets, lets the operator confirm/label `Nama Perangkat / Sumber`, and stores the snapshot in `imported_ledger` (replacing any prior snapshot for the same `source_name` so re-imports never double-count).
  * **Combined View (`Gabungan`):** Displays (1) **Total Gabungan** summing local + all imported devices (Omzet Bersih Cash/QRIS, HPP, Gross Profit, Belanja Gudang, OPEX, Waste, Net Cash Flow), (2) per-device breakdown cards (`LOKAL` vs. each `IMPOR` device, with delete), and (3) a filterable chronological **Buku Besar Gabungan** across all sources and entry types.

---

## 4. SQLite Database Schema (`user_version = 3`)

All stock/order/cash mutations execute atomically inside `db.transaction(...)`. `user_version = 3` is retained so existing v3 installs upgrade/open cleanly without SQLite downgrade errors.
**Numeric discipline:** All `Rp` monetary totals (`price`, `discount`, `total_revenue`, `total_hpp`, `amount`, `opening_cash`) are **`INTEGER`**; fractional unit costs & base quantities (`stock_base`, `qty_base`, `wac_base_cost`, `prep_wac`) are **`REAL`**; timestamps are UTC epoch ms **`INTEGER`**.

| Table | Key Columns | Purpose |
| :--- | :--- | :--- |
| `warehouse_items` | `id`, `name`, `category`, `purchase_unit`, `base_unit`, `conversion`, `yield_pct`, `wac_base_cost`, `stock_base`, `min_alert`, `is_archived` | Level 0 raw materials & live WAC/stock (Kitchen Center) or simplified daily stock items with `conversion=1, yield_pct=100, wac_base_cost=0` (Outlet) |
| `sub_recipes` | `id`, `name`, `output_unit`, `yield_qty`, `track_prep_stock`, `prep_stock`, `prep_wac`, `ingredients_json`, `is_archived` | Level 1 prep templates / optional batch stock (`[{l0Id, qtyBase}]`) |
| `menu_items` | `id`, `name`, `category`, `price`, `components_json`, `is_archived` | POS menu (`[{refType, refId, qty, takeawayOnly}]`; empty `[]` in Outlet simple menu mode) |
| `orders` | `id`, `order_no`, `created_at`, `paid_at`, `paid_session_id`, `voided_at`, `void_session_id`, `void_reason`, `table_tag`, `default_mode`, `status`, `payment_method`, `discount`, `cash_received`, `total_revenue`, `total_hpp` | POS orders (`OPEN` / `PAID` / `VOID`); `discount` stores computed Rp from % discount |
| `order_items` | `id`, `order_id`, `menu_item_id`, `menu_name`, `order_mode`, `qty`, `unit_price`, `unit_hpp`, `note`, `is_canceled` | Line items for instant SQL `GROUP BY` item recaps & safe partial cancel |
| `stock_movements` | `id`, `created_at`, `session_id`, `ref_type`, `ref_id`, `movement_type`, `qty_delta`, `unit_cost`, `total_cost`, `source_id`, `funding_source`, `note` | Append-only ledger (`purchase`, `batch_out`, `batch_in`, `sale`, `void_restore`, `opname`, `waste`); `source_id = order_item_id` on sales/voids |
| `cash_sessions` | `id`, `opened_at`, `closed_at`, `opening_cash`, `expected_cash`, `actual_cash`, `qris_total`, `note` | Shift open/close & cash drawer reconciliation |
| `expenses` | `id`, `session_id`, `created_at`, `category`, `amount`, `funding_source`, `note` | Non-warehouse OPEX (`kas_kasir` vs `kas_owner`), tagged to active `session_id` for the Close Shift OPEX list |
| `app_settings` | `key`, `value` | `store_name`, `order_counter`, `app_mode` (`outlet` \| `kitchen_center`) |
| `imported_ledger` | `id`, `source_name`, `imported_at`, `entry_type`, `created_at`, `title`, `subtitle`, `payment_method`, `funding_source`, `revenue`, `hpp`, `discount`, `expense`, `waste` | Imported cross-device `.xlsx` ledger snapshots combined with local data in `Gabungan` |

---

## 5. Flutter Implementation Summary

Minimal dependencies: `sqflite`, `path`, `share_plus`, `file_picker`, `excel` (`sqflite_common_ffi` in `dev_dependencies` only for desktop unit tests). Pure Dart helpers for `Rp` & date formatting (no `intl` needed). Direct SQLite repository (`AppDb`) + plain Flutter `StatefulWidget` screens—no codegen or state-management boilerplate.

1. **Slice 1 — Foundation, Engine & Tests:** SQLite schema + transaction service, models, pure WAC/HPP/formatting helpers, and SQLite unit tests (WAC edge cases, auto-explode vs batch L1, `- Item` + `Void` non-double-restore, cross-session cash drawer math).
2. **Slice 2 — Warehouse / Simple Outlet Stock & Menu:** First-launch `Outlet` vs. `Kitchen Center` mode chooser; Kitchen Center L0 CRUD + `Catat Belanja` + L0 Price Watch + `Riwayat Belanja Gudang` + Opname/Waste + L1 `Masak +Batch` + L2 Menu editor; Outlet simplified `Stok` (`-1`/`+1`/`Update`) and recipe-free `Menu` editor.
3. **Slice 3 — POS Cashier & Open Bills:** Clean Kasir menu grid (category, name, price only), percentage discount (`0–100%`), per-item mode & notes, Cash/QRIS checkout, Open Bills (`+ Item`, `- Item`, `Bayar`), Order History search + Void/Refund + `Salin Struk`.
4. **Slice 4 — Shift Closing, Sales Recap, Backup & Excel `Gabungan`:** Auto-opened shift + `Modal Awal` + `Tutup Kasir` (with live Shift OPEX list & inline `+ OPEX`), Day/Week/Month/Year SQLite recap + trend line chart + ranked item bars + `Copy Laporan WA`, safe `.db` Backup/Restore, and `.xlsx` Export/Import combined ledger.
