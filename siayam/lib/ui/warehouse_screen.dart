import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../core/costing.dart';
import '../core/format.dart';
import '../data/app_db.dart';
import '../data/db_backup.dart';
import '../data/models.dart';
import 'charts.dart';

enum _WarehouseSubView { l0, l1, l2, history, settings }

enum _StockHistoryPeriod { today, week, month, all }

enum _StockHistoryType { all, purchase, opname, waste, batch, sale }

class WarehouseScreen extends StatefulWidget {
  const WarehouseScreen({
    super.key,
    required this.db,
    this.appMode = AppMode.kitchenCenter,
    required this.refreshTick,
    required this.onDataChanged,
    required this.onAppModeChanged,
    required this.onRestoreDatabase,
  });

  final AppDb db;
  final AppMode appMode;
  final int refreshTick;
  final VoidCallback onDataChanged;
  final ValueChanged<AppMode> onAppModeChanged;
  final Future<void> Function(String backupPath) onRestoreDatabase;

  @override
  State<WarehouseScreen> createState() => _WarehouseScreenState();
}

class _WarehouseScreenState extends State<WarehouseScreen> {
  _WarehouseSubView _subView = _WarehouseSubView.l0;
  bool _loading = true;

  bool get _isOutlet => widget.appMode == AppMode.outlet;

  List<WarehouseItem> _l0Items = const [];
  List<SubRecipe> _l1Items = const [];
  List<MenuItem> _l2Items = const [];
  String _storeName = 'SiAyam';

  String _l0Category = 'Semua';
  final _l0SearchCtrl = TextEditingController();

  // Kitchen Center (Pusat) price graphic state
  int? _selectedPriceItemId;
  List<StockMovement> _selectedPriceHistory = const [];

  // Stock / warehouse history filter state
  final _historySearchCtrl = TextEditingController();
  _StockHistoryPeriod _historyPeriod = _StockHistoryPeriod.month;
  _StockHistoryType _historyType = _StockHistoryType.all;
  FundingSource? _historySource;
  List<StockMovementEntry> _stockHistory = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant WarehouseScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.appMode != widget.appMode && _isOutlet) {
      if (_subView == _WarehouseSubView.l1) {
        _subView = _WarehouseSubView.l0;
      }
      if (_historyType == _StockHistoryType.batch ||
          _historyType == _StockHistoryType.waste) {
        _historyType = _StockHistoryType.all;
      }
    }
    if (oldWidget.refreshTick != widget.refreshTick ||
        oldWidget.db != widget.db ||
        oldWidget.appMode != widget.appMode) {
      _load();
    }
  }

  @override
  void dispose() {
    _l0SearchCtrl.dispose();
    _historySearchCtrl.dispose();
    super.dispose();
  }

  (int?, int?) _historyPeriodBounds() {
    if (_historyPeriod == _StockHistoryPeriod.all) return (null, null);
    final now = DateTime.now();
    final end =
        DateTime(now.year, now.month, now.day, 23, 59, 59, 999).millisecondsSinceEpoch;
    final todayStart = DateTime(now.year, now.month, now.day);
    final start = switch (_historyPeriod) {
      _StockHistoryPeriod.today => todayStart.millisecondsSinceEpoch,
      _StockHistoryPeriod.week =>
        todayStart.subtract(const Duration(days: 6)).millisecondsSinceEpoch,
      _StockHistoryPeriod.month =>
        DateTime(now.year, now.month, 1).millisecondsSinceEpoch,
      _StockHistoryPeriod.all => 0,
    };
    return (start, end);
  }

  List<MovementType>? _selectedMovementTypes() => switch (_historyType) {
        _StockHistoryType.all => null,
        _StockHistoryType.purchase => const [MovementType.purchase],
        _StockHistoryType.opname => const [MovementType.opname],
        _StockHistoryType.waste => const [MovementType.waste],
        _StockHistoryType.batch => const [
            MovementType.batchIn,
            MovementType.batchOut,
          ],
        _StockHistoryType.sale => const [
            MovementType.sale,
            MovementType.voidRestore,
          ],
      };

  Future<void> _reloadStockHistory() async {
    final (startMs, endMs) = _historyPeriodBounds();
    final rows = await widget.db.listStockMovements(
      movementTypes: _selectedMovementTypes(),
      fundingSource: _historySource,
      search: _historySearchCtrl.text,
      startMs: startMs,
      endMs: endMs,
    );
    if (!mounted) return;
    setState(() => _stockHistory = rows);
  }

  Future<void> _load() async {
    final l0 = await widget.db.listWarehouseItems();
    final l1 = await widget.db.listSubRecipes();
    final l2 = await widget.db.listMenuItems();
    final storeName = (await widget.db.getSetting('store_name')) ?? 'SiAyam';
    final (startMs, endMs) = _historyPeriodBounds();
    final history = await widget.db.listStockMovements(
      movementTypes: _selectedMovementTypes(),
      fundingSource: _historySource,
      search: _historySearchCtrl.text,
      startMs: startMs,
      endMs: endMs,
    );
    int? priceItemId = _selectedPriceItemId;
    List<StockMovement> priceHistory = const [];
    if (!_isOutlet && l0.isNotEmpty) {
      final valid = priceItemId != null && l0.any((w) => w.id == priceItemId);
      if (!valid) {
        priceItemId = l0
            .firstWhere(
              (w) => w.wacBaseCost > 0,
              orElse: () => l0.first,
            )
            .id;
      }
      if (priceItemId != null) {
        priceHistory = await widget.db.listPurchaseHistory(
          priceItemId,
          limit: 12,
        );
      }
    } else {
      priceItemId = null;
    }
    if (!mounted) return;
    setState(() {
      _l0Items = l0;
      _l1Items = l1;
      _l2Items = l2;
      _storeName = storeName;
      _stockHistory = history;
      _selectedPriceItemId = priceItemId;
      _selectedPriceHistory = priceHistory;
      _loading = false;
    });
  }

  Future<void> _selectPriceItem(int l0Id) async {
    final hist = await widget.db.listPurchaseHistory(l0Id, limit: 15);
    if (!mounted) return;
    setState(() {
      _selectedPriceItemId = l0Id;
      _selectedPriceHistory = hist;
    });
  }

  int _purchaseUnitPriceOf(StockMovement m, WarehouseItem item) =>
      (m.unitCost * item.conversion * (item.yieldPct / 100.0)).round();

  String _shortDate(int epochMs) {
    final d = DateTime.fromMillisecondsSinceEpoch(epochMs);
    final dd = d.day < 10 ? '0${d.day}' : '${d.day}';
    final mm = d.month < 10 ? '0${d.month}' : '${d.month}';
    return '$dd/$mm';
  }

  Map<int, WarehouseItem> get _l0Map => {for (final i in _l0Items) i.id!: i};
  Map<int, SubRecipe> get _l1Map => {for (final r in _l1Items) r.id!: r};

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  double? _parseDouble(String s) =>
      double.tryParse(s.trim().replaceAll(',', '.'));

  // ── L0 Actions ─────────────────────────────────────────────────────────────

  Future<void> _openL0Editor([WarehouseItem? existing]) async {
    const categories = ['Protein', 'Produce/Bumbu', 'Dry/Oil/Gas', 'Packaging'];
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    var category =
        existing != null && categories.contains(existing.category)
            ? existing.category
            : categories.first;
    final purchaseUnitCtrl =
        TextEditingController(text: existing?.purchaseUnit ?? 'kg');
    final baseUnitCtrl =
        TextEditingController(text: existing?.baseUnit ?? 'g');
    final convCtrl = TextEditingController(
        text: existing != null ? formatQty(existing.conversion) : '1000');
    final yieldCtrl = TextEditingController(
        text: existing != null ? formatQty(existing.yieldPct) : '100');
    final alertCtrl = TextEditingController(
        text: existing != null ? formatQty(existing.minAlert) : '0');

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text(existing == null ? 'Tambah Bahan Baku (L0)' : 'Edit Bahan Baku'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Nama Bahan (misal: Cabai Merah)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: category,
                    decoration: const InputDecoration(
                      labelText: 'Kategori',
                      border: OutlineInputBorder(),
                    ),
                    items: categories
                        .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setDlg(() => category = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: purchaseUnitCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Satuan Beli (kg/karung/pack)',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: baseUnitCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Satuan Pakai (g/ml/pcs)',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: convCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: const InputDecoration(
                            labelText: 'Konversi (isi per 1 beli)',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: yieldCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: const InputDecoration(
                            labelText: 'Yield Bersih (%)',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: alertCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Batas Peringatan Stok Menipis (satuan pakai)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () {
                final conv = _parseDouble(convCtrl.text) ?? 0;
                final yld = _parseDouble(yieldCtrl.text) ?? 0;
                if (nameCtrl.text.trim().isEmpty ||
                    purchaseUnitCtrl.text.trim().isEmpty ||
                    baseUnitCtrl.text.trim().isEmpty ||
                    conv <= 0 ||
                    yld <= 0 ||
                    yld > 100) {
                  return;
                }
                Navigator.pop(ctx, true);
              },
              child: const Text('Simpan'),
            ),
          ],
        ),
      ),
    );

    final name = nameCtrl.text.trim();
    final pUnit = purchaseUnitCtrl.text.trim();
    final bUnit = baseUnitCtrl.text.trim();
    final conv = _parseDouble(convCtrl.text) ?? 0;
    final yld = _parseDouble(yieldCtrl.text) ?? 100;
    final alert = _parseDouble(alertCtrl.text) ?? 0;

    if (ok != true) return;
    await widget.db.saveWarehouseItem(WarehouseItem(
      id: existing?.id,
      name: name,
      category: category,
      purchaseUnit: pUnit,
      baseUnit: bUnit,
      conversion: conv,
      yieldPct: yld,
      wacBaseCost: existing?.wacBaseCost ?? 0,
      stockBase: existing?.stockBase ?? 0,
      minAlert: alert < 0 ? 0 : alert,
    ));
    await _load();
    widget.onDataChanged();
    _toast('Bahan baku "$name" tersimpan');
  }

  Future<void> _openPurchaseDialog(WarehouseItem item) async {
    final qtyCtrl = TextEditingController(text: '1');
    final costCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    var source = FundingSource.kasKasir;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text('Belanja — ${item.name}'),
          content: SizedBox(
            width: 380,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '1 ${item.purchaseUnit} = ${formatQty(item.conversion)} ${item.baseUnit} (Yield ${formatQty(item.yieldPct)}%)',
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: qtyCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: 'Jumlah Beli (${item.purchaseUnit})',
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: costCtrl,
                    autofocus: true,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                      labelText: 'Total Harga Belanja (Rp)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SegmentedButton<FundingSource>(
                    segments: const [
                      ButtonSegment(
                        value: FundingSource.kasKasir,
                        label: Text('Kas Kasir'),
                      ),
                      ButtonSegment(
                        value: FundingSource.kasOwner,
                        label: Text('Kas Owner'),
                      ),
                    ],
                    selected: {source},
                    onSelectionChanged: (s) => setDlg(() => source = s.first),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: noteCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Catatan (supplier / pasar)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  ListenableBuilder(
                    listenable: Listenable.merge([qtyCtrl, costCtrl]),
                    builder: (_, _) {
                      final qty = _parseDouble(qtyCtrl.text) ?? 0;
                      final cost = int.tryParse(costCtrl.text.trim()) ?? 0;
                      if (qty <= 0 || cost < 0) return const SizedBox.shrink();
                      final added = calcAddedUsableBase(
                        purchaseQty: qty,
                        conversion: item.conversion,
                        yieldPct: item.yieldPct,
                      );
                      final nextWac = calcSafeWac(
                        currentStockBase: item.stockBase,
                        currentWac: item.wacBaseCost,
                        addedBase: added,
                        totalPurchaseCost: cost,
                      );
                      return Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.teal.shade50,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '+${formatQty(added)} ${item.baseUnit} bersih • WAC baru: ${formatRp(nextWac.round())}/${item.baseUnit}',
                            style: TextStyle(
                              color: Colors.teal.shade900,
                              fontWeight: FontWeight.w600,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () {
                final qty = _parseDouble(qtyCtrl.text) ?? 0;
                final cost = int.tryParse(costCtrl.text.trim()) ?? -1;
                if (qty <= 0 || cost < 0) return;
                Navigator.pop(ctx, true);
              },
              child: const Text('Catat Belanja'),
            ),
          ],
        ),
      ),
    );

    final qty = _parseDouble(qtyCtrl.text) ?? 0;
    final cost = int.tryParse(costCtrl.text.trim()) ?? 0;
    final note = noteCtrl.text.trim();

    if (ok != true || qty <= 0) return;
    await widget.db.recordPurchase(
      l0Id: item.id!,
      purchaseQty: qty,
      totalCost: cost,
      fundingSource: source,
      note: note,
    );
    await _load();
    widget.onDataChanged();
    _toast('Belanja ${item.name} (${formatRp(cost)}) tercatat');
  }

  Future<void> _openOpnameDialog({
    required RefType refType,
    required int refId,
    required String name,
    required String unit,
    required double currentStock,
  }) async {
    final ctrl = TextEditingController(text: formatQty(currentStock));
    final noteCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Stock Opname — $name'),
        content: SizedBox(
          width: 340,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Stok sistem saat ini: ${formatQty(currentStock)} $unit'),
                const SizedBox(height: 10),
                TextField(
                  controller: ctrl,
                  autofocus: true,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: 'Stok Fisik Aktual ($unit)',
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: noteCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Catatan Opname',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () {
              if (_parseDouble(ctrl.text) == null) return;
              Navigator.pop(ctx, true);
            },
            child: const Text('Simpan Opname'),
          ),
        ],
      ),
    );

    final actual = _parseDouble(ctrl.text);
    final note = noteCtrl.text.trim();
    if (ok != true || actual == null) return;

    await widget.db.recordOpname(
      refType: refType,
      refId: refId,
      actualStock: actual,
      note: note,
    );
    await _load();
    widget.onDataChanged();
    _toast('Opname $name diperbarui ke ${formatQty(actual)} $unit');
  }

  Future<void> _openWasteDialog({
    required RefType refType,
    required int refId,
    required String name,
    required String unit,
  }) async {
    final qtyCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Catat Waste / Rusak — $name'),
        content: SizedBox(
          width: 340,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: qtyCtrl,
                  autofocus: true,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: 'Jumlah Terbuang ($unit)',
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: noteCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Alasan (gosong, basi, tumpah, sisa tutup)',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () {
              if ((_parseDouble(qtyCtrl.text) ?? 0) <= 0) return;
              Navigator.pop(ctx, true);
            },
            child: const Text('Catat Waste'),
          ),
        ],
      ),
    );

    final qty = _parseDouble(qtyCtrl.text) ?? 0;
    final note = noteCtrl.text.trim();
    if (ok != true || qty <= 0) return;

    await widget.db.recordWaste(
      refType: refType,
      refId: refId,
      qty: qty,
      note: note,
    );
    await _load();
    widget.onDataChanged();
    _toast('Waste $name (${formatQty(qty)} $unit) tercatat');
  }

  Future<void> _showL0DetailDialog(WarehouseItem item) async {
    final history = await widget.db.listPurchaseHistory(item.id!, limit: 10);
    if (!mounted) return;

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${item.name} (${item.category})'),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Stok: ${formatQty(item.stockBase)} ${item.baseUnit}  •  '
                  'WAC: ${formatRp(item.wacBaseCost.round())}/${item.baseUnit}',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                Text(
                  '1 ${item.purchaseUnit} = ${formatQty(item.conversion)} ${item.baseUnit} • '
                  'Yield ${formatQty(item.yieldPct)}% • Min Alert ${formatQty(item.minAlert)} ${item.baseUnit}',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
                const Divider(height: 20),
                const Text(
                  'Riwayat Harga Beli (L0 Price Watch)',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                if (history.isEmpty)
                  const Text(
                    'Belum ada riwayat belanja.',
                    style: TextStyle(color: Colors.grey),
                  )
                else ...[
                  Text(
                    'Grafik Harga per ${item.purchaseUnit}',
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 6),
                  TrendLineChart(
                    height: 140,
                    labels: [
                      for (final h in history.reversed) _shortDate(h.createdAt),
                    ],
                    series: [
                      ChartSeries(
                        values: [
                          for (final h in history.reversed)
                            _purchaseUnitPriceOf(h, item),
                        ],
                        color: Colors.teal,
                        strokeWidth: 2.5,
                        fillArea: true,
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  for (var i = 0; i < history.length; i++)
                    Builder(builder: (_) {
                      final h = history[i];
                      String pctBadge = '';
                      if (i + 1 < history.length &&
                          history[i + 1].unitCost > 0) {
                        final prev = history[i + 1].unitCost;
                        final pct = ((h.unitCost - prev) / prev) * 100;
                        final sign = pct >= 0 ? '+' : '';
                        pctBadge = ' ($sign${pct.toStringAsFixed(1)}%)';
                      }
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${formatDate(h.createdAt)} • +${formatQty(h.qtyDelta)} ${item.baseUnit}',
                                    style: const TextStyle(fontSize: 13),
                                  ),
                                  if (h.note.isNotEmpty)
                                    Text(
                                      h.note,
                                      style: const TextStyle(
                                          fontSize: 11, color: Colors.grey),
                                    ),
                                ],
                              ),
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  formatRp(h.totalCost),
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w600),
                                ),
                                Text(
                                  '${formatRp(h.unitCost.round())}/${item.baseUnit}$pctBadge',
                                  style: const TextStyle(
                                      fontSize: 11, color: Colors.teal),
                                ),
                              ],
                            ),
                          ],
                        ),
                      );
                    }),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              Navigator.pop(ctx);
              await _openOpnameDialog(
                refType: RefType.l0,
                refId: item.id!,
                name: item.name,
                unit: item.baseUnit,
                currentStock: item.stockBase,
              );
            },
            child: const Text('Opname'),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(ctx);
              await _openWasteDialog(
                refType: RefType.l0,
                refId: item.id!,
                name: item.name,
                unit: item.baseUnit,
              );
            },
            child: const Text('Waste'),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(ctx);
              await _openL0Editor(item);
            },
            child: const Text('Edit'),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            onPressed: () async {
              Navigator.pop(ctx);
              await widget.db.archiveWarehouseItem(item.id!);
              await _load();
              widget.onDataChanged();
              _toast('${item.name} diarsipkan');
            },
            child: const Text('Arsipkan'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Tutup'),
          ),
        ],
      ),
    );
  }

  // ── L1 Actions ─────────────────────────────────────────────────────────────

  Future<void> _openL1Editor([SubRecipe? existing]) async {
    if (_l0Items.isEmpty) {
      _toast('Tambahkan minimal 1 Bahan Baku (L0) terlebih dahulu');
      return;
    }

    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final unitCtrl =
        TextEditingController(text: existing?.outputUnit ?? 'porsi');
    final yieldCtrl = TextEditingController(
        text: existing != null ? formatQty(existing.yieldQty) : '10');
    var trackPrep = existing?.trackPrepStock ?? false;

    final rows = <({int l0Id, TextEditingController qtyCtrl})>[
      if (existing != null)
        for (final ing in existing.ingredients)
          (
            l0Id: _l0Map.containsKey(ing.l0Id) ? ing.l0Id : _l0Items.first.id!,
            qtyCtrl: TextEditingController(text: formatQty(ing.qtyBase)),
          )
      else
        (
          l0Id: _l0Items.first.id!,
          qtyCtrl: TextEditingController(text: '100'),
        ),
    ];

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text(existing == null ? 'Tambah Resep Prep (L1)' : 'Edit Resep Prep'),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Nama Resep Prep (misal: Sambal Merah)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: yieldCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: const InputDecoration(
                            labelText: 'Hasil per Batch',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: unitCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Satuan Output (porsi/ptg)',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Lacak Stok Batch (Masak +Batch)'),
                    subtitle: Text(
                      trackPrep
                          ? 'Stok prep dipotong saat jual; isi via Masak +Batch'
                          : 'Auto-potong bahan baku L0 langsung saat jual',
                      style: const TextStyle(fontSize: 12),
                    ),
                    value: trackPrep,
                    onChanged: (v) => setDlg(() => trackPrep = v),
                  ),
                  const Divider(),
                  const Text(
                    'Komposisi Bahan Baku (L0)',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  for (var i = 0; i < rows.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        children: [
                          Expanded(
                            flex: 3,
                            child: DropdownButtonFormField<int>(
                              initialValue: rows[i].l0Id,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                              items: _l0Items
                                  .map((w) => DropdownMenuItem(
                                        value: w.id!,
                                        child: Text(
                                          '${w.name} (${w.baseUnit})',
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ))
                                  .toList(),
                              onChanged: (v) {
                                if (v == null) return;
                                setDlg(() {
                                  rows[i] = (
                                    l0Id: v,
                                    qtyCtrl: rows[i].qtyCtrl,
                                  );
                                });
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            flex: 2,
                            child: TextField(
                              controller: rows[i].qtyCtrl,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                              decoration: InputDecoration(
                                isDense: true,
                                labelText:
                                    _l0Map[rows[i].l0Id]?.baseUnit ?? 'qty',
                                border: const OutlineInputBorder(),
                              ),
                            ),
                          ),
                          IconButton(
                            onPressed: rows.length > 1
                                ? () => setDlg(() {
                                      final removed = rows.removeAt(i);
                                      removed.qtyCtrl.dispose();
                                    })
                                : null,
                            icon: const Icon(Icons.close, size: 18),
                          ),
                        ],
                      ),
                    ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => setDlg(() {
                        rows.add((
                          l0Id: _l0Items.first.id!,
                          qtyCtrl: TextEditingController(text: '100'),
                        ));
                      }),
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('+ Bahan L0'),
                    ),
                  ),
                  ListenableBuilder(
                    listenable: Listenable.merge([
                      yieldCtrl,
                      unitCtrl,
                      for (final r in rows) r.qtyCtrl,
                    ]),
                    builder: (_, _) {
                      final yld = _parseDouble(yieldCtrl.text) ?? 1;
                      var batchCost = 0.0;
                      for (final r in rows) {
                        final q = _parseDouble(r.qtyCtrl.text) ?? 0;
                        final l0 = _l0Map[r.l0Id];
                        if (l0 != null && q > 0) batchCost += q * l0.wacBaseCost;
                      }
                      final unitCost = yld > 0 ? batchCost / yld : 0.0;
                      final u = unitCtrl.text.trim();
                      return Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.teal.shade50,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          'Estimasi Biaya Batch: ${formatRp(batchCost.round())}  •  '
                          'HPP: ${formatRp(unitCost.round())}/${u.isEmpty ? 'unit' : u}',
                          style: TextStyle(
                            color: Colors.teal.shade900,
                            fontWeight: FontWeight.w600,
                            fontSize: 12,
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () {
                final yld = _parseDouble(yieldCtrl.text) ?? 0;
                if (nameCtrl.text.trim().isEmpty ||
                    unitCtrl.text.trim().isEmpty ||
                    yld <= 0) {
                  return;
                }
                Navigator.pop(ctx, true);
              },
              child: const Text('Simpan'),
            ),
          ],
        ),
      ),
    );

    final name = nameCtrl.text.trim();
    final outUnit = unitCtrl.text.trim();
    final yld = _parseDouble(yieldCtrl.text) ?? 1;
    final ingredients = <RecipeIngredient>[
      for (final r in rows)
        if ((_parseDouble(r.qtyCtrl.text) ?? 0) > 0)
          RecipeIngredient(
            l0Id: r.l0Id,
            qtyBase: _parseDouble(r.qtyCtrl.text)!,
          ),
    ];

    if (ok != true || ingredients.isEmpty) return;
    await widget.db.saveSubRecipe(SubRecipe(
      id: existing?.id,
      name: name,
      outputUnit: outUnit,
      yieldQty: yld,
      trackPrepStock: trackPrep,
      prepStock: existing?.prepStock ?? 0,
      prepWac: existing?.prepWac ?? 0,
      ingredients: ingredients,
    ));
    await _load();
    widget.onDataChanged();
    _toast('Resep prep "$name" tersimpan');
  }

  Future<void> _openCookBatchDialog(SubRecipe recipe) async {
    final multCtrl = TextEditingController(text: '1');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Masak +Batch — ${recipe.name}'),
        content: SizedBox(
          width: 340,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '1 Batch menghasilkan ${formatQty(recipe.yieldQty)} ${recipe.outputUnit}',
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final preset in const ['0.5', '1', '2', '3'])
                      ActionChip(
                        label: Text('${preset}x'),
                        onPressed: () => multCtrl.text = preset,
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: multCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'Jumlah Batch',
                    border: OutlineInputBorder(),
                  ),
                ),
                ListenableBuilder(
                  listenable: multCtrl,
                  builder: (_, _) {
                    final m = _parseDouble(multCtrl.text) ?? 0;
                    if (m <= 0) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        '+${formatQty(recipe.yieldQty * m)} ${recipe.outputUnit} (bahan L0 otomatis terpotong)',
                        style: Theme.of(ctx).textTheme.bodySmall,
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () {
              if ((_parseDouble(multCtrl.text) ?? 0) <= 0) return;
              Navigator.pop(ctx, true);
            },
            child: const Text('Masak Sekarang'),
          ),
        ],
      ),
    );
    final mult = _parseDouble(multCtrl.text) ?? 0;
    if (ok != true || mult <= 0) return;

    await widget.db.cookBatch(subRecipeId: recipe.id!, batchMultiplier: mult);
    await _load();
    widget.onDataChanged();
    _toast(
      'Masak ${formatQty(mult)}x ${recipe.name} (+${formatQty(recipe.yieldQty * mult)} ${recipe.outputUnit})',
    );
  }

  // ── L2 Actions ─────────────────────────────────────────────────────────────

  Future<void> _openL2Editor([MenuItem? existing]) async {
    if (_l0Items.isEmpty && _l1Items.isEmpty) {
      _toast('Tambahkan Bahan Baku (L0) atau Prep (L1) terlebih dahulu');
      return;
    }

    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final catCtrl = TextEditingController(text: existing?.category ?? 'Paket');
    final priceCtrl = TextEditingController(
      text: existing != null ? '${existing.price}' : '15000',
    );

    final defaultRefType = _l1Items.isNotEmpty ? RefType.l1 : RefType.l0;
    final defaultRefId =
        defaultRefType == RefType.l1 ? _l1Items.first.id! : _l0Items.first.id!;

    final rows = <({
      RefType refType,
      int refId,
      TextEditingController qtyCtrl,
      bool takeawayOnly,
    })>[
      if (existing != null)
        for (final c in existing.components)
          (
            refType: c.refType,
            refId: c.refId,
            qtyCtrl: TextEditingController(text: formatQty(c.qty)),
            takeawayOnly: c.takeawayOnly,
          )
      else
        (
          refType: defaultRefType,
          refId: defaultRefId,
          qtyCtrl: TextEditingController(text: '1'),
          takeawayOnly: false,
        ),
    ];

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text(existing == null ? 'Tambah Menu POS (L2)' : 'Edit Menu POS'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Nama Menu (misal: Paket Original)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: catCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Kategori (Paket / Add-On)',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: priceCtrl,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly
                          ],
                          decoration: const InputDecoration(
                            labelText: 'Harga Jual (Rp)',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: 20),
                  const Text(
                    'Komponen Resep & Kemasan',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  for (var i = 0; i < rows.length; i++)
                    Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.grey.shade300),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              DropdownButton<RefType>(
                                value: rows[i].refType,
                                items: [
                                  if (_l1Items.isNotEmpty)
                                    const DropdownMenuItem(
                                      value: RefType.l1,
                                      child: Text('L1'),
                                    ),
                                  if (_l0Items.isNotEmpty)
                                    const DropdownMenuItem(
                                      value: RefType.l0,
                                      child: Text('L0'),
                                    ),
                                ],
                                onChanged: (t) {
                                  if (t == null) return;
                                  final newId = t == RefType.l1
                                      ? _l1Items.first.id!
                                      : _l0Items.first.id!;
                                  setDlg(() {
                                    rows[i] = (
                                      refType: t,
                                      refId: newId,
                                      qtyCtrl: rows[i].qtyCtrl,
                                      takeawayOnly: rows[i].takeawayOnly,
                                    );
                                  });
                                },
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: DropdownButtonFormField<int>(
                                  initialValue: rows[i].refType == RefType.l1
                                      ? (_l1Map.containsKey(rows[i].refId)
                                          ? rows[i].refId
                                          : _l1Items.first.id!)
                                      : (_l0Map.containsKey(rows[i].refId)
                                          ? rows[i].refId
                                          : _l0Items.first.id!),
                                  isExpanded: true,
                                  decoration: const InputDecoration(
                                    isDense: true,
                                    border: OutlineInputBorder(),
                                  ),
                                  items: rows[i].refType == RefType.l1
                                      ? _l1Items
                                          .map((r) => DropdownMenuItem(
                                                value: r.id!,
                                                child: Text(
                                                  '${r.name} (${r.outputUnit})',
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                              ))
                                          .toList()
                                      : _l0Items
                                          .map((w) => DropdownMenuItem(
                                                value: w.id!,
                                                child: Text(
                                                  '${w.name} (${w.baseUnit})',
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                              ))
                                          .toList(),
                                  onChanged: (id) {
                                    if (id == null) return;
                                    setDlg(() {
                                      rows[i] = (
                                        refType: rows[i].refType,
                                        refId: id,
                                        qtyCtrl: rows[i].qtyCtrl,
                                        takeawayOnly: rows[i].takeawayOnly,
                                      );
                                    });
                                  },
                                ),
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                onPressed: rows.length > 1
                                    ? () => setDlg(() {
                                          final rem = rows.removeAt(i);
                                          rem.qtyCtrl.dispose();
                                        })
                                    : null,
                                icon: const Icon(Icons.close, size: 18),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              SizedBox(
                                width: 88,
                                child: TextField(
                                  controller: rows[i].qtyCtrl,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                          decimal: true),
                                  decoration: const InputDecoration(
                                    isDense: true,
                                    labelText: 'Qty',
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: InkWell(
                                  onTap: () => setDlg(() {
                                    rows[i] = (
                                      refType: rows[i].refType,
                                      refId: rows[i].refId,
                                      qtyCtrl: rows[i].qtyCtrl,
                                      takeawayOnly: !rows[i].takeawayOnly,
                                    );
                                  }),
                                  child: Row(
                                    children: [
                                      Checkbox(
                                        visualDensity: VisualDensity.compact,
                                        value: rows[i].takeawayOnly,
                                        onChanged: (v) => setDlg(() {
                                          rows[i] = (
                                            refType: rows[i].refType,
                                            refId: rows[i].refId,
                                            qtyCtrl: rows[i].qtyCtrl,
                                            takeawayOnly: v ?? false,
                                          );
                                        }),
                                      ),
                                      const Flexible(
                                        child: Text(
                                          'Takeaway Only',
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(fontSize: 12),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => setDlg(() {
                        rows.add((
                          refType: defaultRefType,
                          refId: defaultRefId,
                          qtyCtrl: TextEditingController(text: '1'),
                          takeawayOnly: false,
                        ));
                      }),
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('+ Komponen'),
                    ),
                  ),
                  ListenableBuilder(
                    listenable: Listenable.merge([
                      priceCtrl,
                      for (final r in rows) r.qtyCtrl,
                    ]),
                    builder: (_, _) {
                      final price = int.tryParse(priceCtrl.text.trim()) ?? 0;
                      final draft = MenuItem(
                        name: nameCtrl.text.trim(),
                        category: catCtrl.text.trim(),
                        price: price,
                        components: [
                          for (final r in rows)
                            if ((_parseDouble(r.qtyCtrl.text) ?? 0) > 0)
                              MenuComponent(
                                refType: r.refType,
                                refId: r.refId,
                                qty: _parseDouble(r.qtyCtrl.text)!,
                                takeawayOnly: r.takeawayOnly,
                              ),
                        ],
                      );
                      final hppDi = calcMenuUnitHpp(
                        draft,
                        mode: OrderMode.dineIn,
                        l0Map: _l0Map,
                        l1Map: _l1Map,
                      );
                      final hppTa = calcMenuUnitHpp(
                        draft,
                        mode: OrderMode.takeaway,
                        l0Map: _l0Map,
                        l1Map: _l1Map,
                      );
                      final mDi =
                          price > 0 ? (price - hppDi) / price * 100 : 0.0;
                      final mTa =
                          price > 0 ? (price - hppTa) / price * 100 : 0.0;
                      return Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.teal.shade50,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Dine-In  : HPP ${formatRp(hppDi)} • Margin ${mDi.toStringAsFixed(1)}%',
                              style: TextStyle(
                                color: Colors.teal.shade900,
                                fontWeight: FontWeight.w600,
                                fontSize: 12,
                              ),
                            ),
                            Text(
                              'Takeaway : HPP ${formatRp(hppTa)} • Margin ${mTa.toStringAsFixed(1)}%',
                              style: TextStyle(
                                color: Colors.teal.shade900,
                                fontWeight: FontWeight.w600,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () {
                if (nameCtrl.text.trim().isEmpty ||
                    catCtrl.text.trim().isEmpty) {
                  return;
                }
                Navigator.pop(ctx, true);
              },
              child: const Text('Simpan'),
            ),
          ],
        ),
      ),
    );

    final name = nameCtrl.text.trim();
    final cat = catCtrl.text.trim();
    final price = int.tryParse(priceCtrl.text.trim()) ?? 0;
    final comps = <MenuComponent>[
      for (final r in rows)
        if ((_parseDouble(r.qtyCtrl.text) ?? 0) > 0)
          MenuComponent(
            refType: r.refType,
            refId: r.refId,
            qty: _parseDouble(r.qtyCtrl.text)!,
            takeawayOnly: r.takeawayOnly,
          ),
    ];

    if (ok != true) return;
    await widget.db.saveMenuItem(MenuItem(
      id: existing?.id,
      name: name,
      category: cat,
      price: price,
      components: comps,
    ));
    await _load();
    widget.onDataChanged();
    _toast('Menu "$name" tersimpan');
  }

  // ── Outlet Simplified Stock & Menu Actions ─────────────────────────────────

  // ponytail: Outlet stock price reuses warehouse_items.wac_base_cost & recordPurchase (conversion=1, yield=100);
  // ceiling: no per-supplier invoice/unit-conversion tracking in Outlet tab; switch to Kitchen Center mode for full L0/L1 costing.
  Future<void> _openSimpleStockEditor([WarehouseItem? existing]) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final unitCtrl = TextEditingController(text: existing?.baseUnit ?? 'pcs');
    final qtyCtrl = TextEditingController(
      text: existing != null ? formatQty(existing.stockBase) : '0',
    );
    final priceCtrl = TextEditingController(
      text: existing != null && existing.wacBaseCost > 0
          ? formatQty(existing.wacBaseCost)
          : '',
    );
    var recordInitialPurchase = false;
    var fundingSource = FundingSource.kasKasir;

    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text(existing == null ? 'Tambah Stok' : 'Edit Stok'),
          content: SizedBox(
            width: 360,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: nameCtrl,
                    autofocus: existing == null,
                    decoration: const InputDecoration(
                      labelText: 'Nama Item (Ayam Mentah, Box Sambal, dll)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: qtyCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Jumlah Stok',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: unitCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Satuan (ekor/box/pcs)',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: priceCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Harga / Satuan (Rp, opsional)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  if (existing == null)
                    ListenableBuilder(
                      listenable: Listenable.merge([qtyCtrl, priceCtrl]),
                      builder: (_, _) {
                        final qty = _parseDouble(qtyCtrl.text) ?? 0;
                        final unitPrice = _parseDouble(priceCtrl.text) ?? 0;
                        if (qty <= 0 || unitPrice <= 0) {
                          return const SizedBox.shrink();
                        }
                        final total = (qty * unitPrice).round();
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const SizedBox(height: 6),
                            CheckboxListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              controlAffinity: ListTileControlAffinity.leading,
                              title: Text(
                                'Catat sebagai belanja (${formatRp(total)})',
                                style: const TextStyle(fontSize: 13),
                              ),
                              value: recordInitialPurchase,
                              onChanged: (v) => setDlg(
                                () => recordInitialPurchase = v ?? false,
                              ),
                            ),
                            if (recordInitialPurchase) ...[
                              const SizedBox(height: 4),
                              SegmentedButton<FundingSource>(
                                showSelectedIcon: false,
                                segments: const [
                                  ButtonSegment(
                                    value: FundingSource.kasKasir,
                                    label: Text('Kas Kasir'),
                                  ),
                                  ButtonSegment(
                                    value: FundingSource.kasOwner,
                                    label: Text('Kas Owner'),
                                  ),
                                ],
                                selected: {fundingSource},
                                onSelectionChanged: (s) =>
                                    setDlg(() => fundingSource = s.first),
                              ),
                            ],
                          ],
                        );
                      },
                    ),
                ],
              ),
            ),
          ),
          actions: [
            if (existing != null)
              TextButton(
                style: TextButton.styleFrom(foregroundColor: Colors.red),
                onPressed: () => Navigator.pop(ctx, 'archive'),
                child: const Text('Hapus'),
              ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () {
                if (nameCtrl.text.trim().isEmpty ||
                    unitCtrl.text.trim().isEmpty ||
                    _parseDouble(qtyCtrl.text) == null) {
                  return;
                }
                Navigator.pop(ctx, 'save');
              },
              child: const Text('Simpan'),
            ),
          ],
        ),
      ),
    );

    if (action == 'archive' && existing?.id != null) {
      await widget.db.archiveWarehouseItem(existing!.id!);
      await _load();
      widget.onDataChanged();
      _toast('Stok "${existing.name}" dihapus');
      return;
    }
    if (action != 'save') return;

    final name = nameCtrl.text.trim();
    final unit = unitCtrl.text.trim();
    final qty = _parseDouble(qtyCtrl.text) ?? 0;
    final rawPrice = _parseDouble(priceCtrl.text) ?? 0;
    final unitPrice = rawPrice < 0 ? 0.0 : rawPrice;
    final logPurchase =
        existing == null && recordInitialPurchase && qty > 0 && unitPrice > 0;
    final logInitialStock = existing == null && !logPurchase && qty != 0;
    final logStockEdit = existing != null && qty != existing.stockBase;

    final savedId = await widget.db.saveWarehouseItem(WarehouseItem(
      id: existing?.id,
      name: name,
      category: existing?.category ?? 'Stok',
      purchaseUnit: existing?.purchaseUnit ?? unit,
      baseUnit: unit,
      conversion: existing?.conversion ?? 1,
      yieldPct: existing?.yieldPct ?? 100,
      wacBaseCost: logPurchase ? 0 : unitPrice,
      stockBase: logPurchase || logInitialStock
          ? 0
          : (logStockEdit ? existing.stockBase : qty),
      minAlert: existing?.minAlert ?? 0,
    ));
    if (logPurchase) {
      final totalCost = (qty * unitPrice).round();
      await widget.db.recordPurchase(
        l0Id: savedId,
        purchaseQty: qty,
        totalCost: totalCost,
        fundingSource: fundingSource,
        note: 'Belanja stok awal',
      );
    } else if (logInitialStock) {
      await widget.db.adjustSimpleStock(
        l0Id: savedId,
        delta: qty,
        note: 'Stok awal outlet',
      );
    } else if (logStockEdit) {
      await widget.db.recordOpname(
        refType: RefType.l0,
        refId: savedId,
        actualStock: qty,
        note: 'Edit stok outlet',
      );
    }
    await _load();
    widget.onDataChanged();
    _toast(
      logPurchase
          ? 'Stok "$name" & belanja ${formatRp((qty * unitPrice).round())} tercatat'
          : 'Stok "$name" tersimpan',
    );
  }

  Future<void> _openAdjustSimpleStockDialog(WarehouseItem item) async {
    var mode = 'add'; // 'add', 'sub', 'set'
    var fundingSource = FundingSource.kasKasir;
    final qtyCtrl = TextEditingController();
    final costCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text('Update Stok — ${item.name}'),
          content: SizedBox(
            width: 360,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Stok saat ini: ${formatQty(item.stockBase)} ${item.baseUnit}'
                    '${item.wacBaseCost > 0 ? ' • ${formatRp(item.wacBaseCost.round())}/${item.baseUnit}' : ''}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 10),
                  SegmentedButton<String>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: 'add', label: Text('+ Tambah')),
                      ButtonSegment(value: 'sub', label: Text('- Kurangi')),
                      ButtonSegment(value: 'set', label: Text('Set Total')),
                    ],
                    selected: {mode},
                    onSelectionChanged: (s) => setDlg(() => mode = s.first),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: qtyCtrl,
                    autofocus: true,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: switch (mode) {
                        'add' => 'Jumlah Masuk (${item.baseUnit})',
                        'sub' => 'Jumlah Keluar (${item.baseUnit})',
                        _ => 'Total Stok Baru (${item.baseUnit})',
                      },
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  if (mode == 'add') ...[
                    const SizedBox(height: 10),
                    TextField(
                      controller: costCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: const InputDecoration(
                        labelText: 'Total Harga Beli (Rp, opsional)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    ListenableBuilder(
                      listenable: Listenable.merge([qtyCtrl, costCtrl]),
                      builder: (_, _) {
                        final totalCost =
                            int.tryParse(costCtrl.text.trim()) ?? 0;
                        if (totalCost <= 0) return const SizedBox.shrink();
                        final qty = _parseDouble(qtyCtrl.text) ?? 0;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const SizedBox(height: 8),
                            SegmentedButton<FundingSource>(
                              showSelectedIcon: false,
                              segments: const [
                                ButtonSegment(
                                  value: FundingSource.kasKasir,
                                  label: Text('Kas Kasir'),
                                ),
                                ButtonSegment(
                                  value: FundingSource.kasOwner,
                                  label: Text('Kas Owner'),
                                ),
                              ],
                              selected: {fundingSource},
                              onSelectionChanged: (s) =>
                                  setDlg(() => fundingSource = s.first),
                            ),
                            if (qty > 0) ...[
                              const SizedBox(height: 6),
                              Text(
                                '${formatRp((totalCost / qty).round())}/${item.baseUnit} • Tercatat di Rekap Belanja',
                                style: Theme.of(ctx).textTheme.bodySmall,
                              ),
                            ],
                          ],
                        );
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () {
                final v = _parseDouble(qtyCtrl.text);
                if (v == null) return;
                if (mode != 'set' && v <= 0) return;
                Navigator.pop(ctx, true);
              },
              child: const Text('Simpan'),
            ),
          ],
        ),
      ),
    );

    final v = _parseDouble(qtyCtrl.text);
    final totalCost = int.tryParse(costCtrl.text.trim()) ?? 0;
    if (ok != true || v == null) return;
    if (mode == 'set') {
      await widget.db.recordOpname(
        refType: RefType.l0,
        refId: item.id!,
        actualStock: v,
        note: 'Set stok outlet',
      );
    } else if (mode == 'add' && totalCost > 0) {
      final purchaseQty = v / (item.conversion * (item.yieldPct / 100.0));
      await widget.db.recordPurchase(
        l0Id: item.id!,
        purchaseQty: purchaseQty,
        totalCost: totalCost,
        fundingSource: fundingSource,
        note: 'Belanja stok outlet',
      );
    } else {
      await widget.db.adjustSimpleStock(
        l0Id: item.id!,
        delta: mode == 'add' ? v : -v,
        note: mode == 'add' ? 'Tambah stok outlet' : 'Kurangi stok outlet',
      );
    }
    await _load();
    widget.onDataChanged();
    _toast(
      mode == 'add' && totalCost > 0
          ? 'Belanja ${item.name} (${formatRp(totalCost)}) tercatat'
          : 'Stok ${item.name} diperbarui',
    );
  }

  // ponytail: Outlet simple menu links directly to flat L0 stock items (no L1 prep or takeaway-only toggle);
  // ceiling: cannot attach L1 sub-recipes or takeaway-only packaging from Outlet UI; switch to Kitchen Center mode for full L0/L1/L2 recipes.
  Future<void> _openSimpleMenuEditor([MenuItem? existing]) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final catCtrl = TextEditingController(text: existing?.category ?? 'Paket');
    final priceCtrl = TextEditingController(
      text: existing != null ? '${existing.price}' : '',
    );

    final preservedL1 = [
      if (existing != null)
        ...existing.components.where((c) => c.refType == RefType.l1),
    ];
    var nextRowKey = 0;
    final rows = <({
      int rowKey,
      int l0Id,
      TextEditingController qtyCtrl,
      bool takeawayOnly,
    })>[
      if (existing != null)
        for (final c in existing.components)
          if (c.refType == RefType.l0 && _l0Map.containsKey(c.refId))
            (
              rowKey: nextRowKey++,
              l0Id: c.refId,
              qtyCtrl: TextEditingController(text: formatQty(c.qty)),
              takeawayOnly: c.takeawayOnly,
            ),
    ];

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text(existing == null ? 'Tambah Menu' : 'Edit Menu'),
          content: SizedBox(
            width: 400,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: nameCtrl,
                    autofocus: existing == null,
                    decoration: const InputDecoration(
                      labelText: 'Nama Menu (misal: Paket Original)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: catCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Kategori (Paket / Minuman / Add-On)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: priceCtrl,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                      labelText: 'Harga Jual (Rp)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const Divider(height: 20),
                  const Text(
                    'Potong Stok Otomatis (Opsional)',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  const SizedBox(height: 6),
                  if (_l0Items.isEmpty)
                    Text(
                      'Tambah item di tab Stok dulu jika ingin stok otomatis berkurang saat terjual.',
                      style: Theme.of(ctx).textTheme.bodySmall,
                    )
                  else ...[
                    for (var i = 0; i < rows.length; i++)
                      Padding(
                        key: ValueKey(rows[i].rowKey),
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          children: [
                            Expanded(
                              child: DropdownButtonFormField<int>(
                                initialValue: rows[i].l0Id,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  isDense: true,
                                  border: OutlineInputBorder(),
                                ),
                                items: _l0Items
                                    .map((w) => DropdownMenuItem(
                                          value: w.id!,
                                          child: Text(
                                            '${w.name} (${w.baseUnit})',
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ))
                                    .toList(),
                                onChanged: (id) {
                                  if (id == null) return;
                                  setDlg(() {
                                    rows[i] = (
                                      rowKey: rows[i].rowKey,
                                      l0Id: id,
                                      qtyCtrl: rows[i].qtyCtrl,
                                      takeawayOnly: rows[i].takeawayOnly,
                                    );
                                  });
                                },
                              ),
                            ),
                            const SizedBox(width: 6),
                            SizedBox(
                              width: 72,
                              child: TextField(
                                controller: rows[i].qtyCtrl,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                  decimal: true,
                                ),
                                decoration: const InputDecoration(
                                  isDense: true,
                                  labelText: 'Qty',
                                  border: OutlineInputBorder(),
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Hapus',
                              visualDensity: VisualDensity.compact,
                              onPressed: () => setDlg(() {
                                final removed = rows.removeAt(i);
                                removed.qtyCtrl.dispose();
                              }),
                              icon: const Icon(Icons.close, size: 18),
                            ),
                          ],
                        ),
                      ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => setDlg(() {
                          final used = {for (final r in rows) r.l0Id};
                          final nextItem = _l0Items.firstWhere(
                            (w) => !used.contains(w.id),
                            orElse: () => _l0Items.first,
                          );
                          rows.add((
                            rowKey: nextRowKey++,
                            l0Id: nextItem.id!,
                            qtyCtrl: TextEditingController(text: '1'),
                            takeawayOnly: false,
                          ));
                        }),
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('+ Potong Stok'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () {
                if (nameCtrl.text.trim().isEmpty ||
                    catCtrl.text.trim().isEmpty) {
                  return;
                }
                Navigator.pop(ctx, true);
              },
              child: const Text('Simpan'),
            ),
          ],
        ),
      ),
    );

    if (ok != true) return;
    final name = nameCtrl.text.trim();
    final cat = catCtrl.text.trim();
    final price = int.tryParse(priceCtrl.text.trim()) ?? 0;
    final components = <MenuComponent>[
      ...preservedL1,
      for (final r in rows)
        if ((_parseDouble(r.qtyCtrl.text) ?? 0) > 0)
          MenuComponent(
            refType: RefType.l0,
            refId: r.l0Id,
            qty: _parseDouble(r.qtyCtrl.text)!,
            takeawayOnly: r.takeawayOnly,
          ),
    ];
    await widget.db.saveMenuItem(MenuItem(
      id: existing?.id,
      name: name,
      category: cat,
      price: price,
      components: components,
    ));
    await _load();
    widget.onDataChanged();
    _toast('Menu "$name" tersimpan');
  }

  Future<void> _switchAppModeDialog() async {
    var selected = widget.appMode;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('Mode Perangkat'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SegmentedButton<AppMode>(
                  segments: const [
                    ButtonSegment(
                      value: AppMode.outlet,
                      label: Text('Outlet'),
                    ),
                    ButtonSegment(
                      value: AppMode.kitchenCenter,
                      label: Text('Kitchen Center'),
                    ),
                  ],
                  selected: {selected},
                  onSelectionChanged: (s) => setDlg(() => selected = s.first),
                ),
                const SizedBox(height: 10),
                Text(
                  selected == AppMode.outlet
                      ? 'Outlet: stok harian sederhana & menu simpel tanpa gudang L0/L1.'
                      : 'Kitchen Center: gudang bahan L0, resep prep L1, menu HPP & riwayat belanja.',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Simpan'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || selected == widget.appMode) return;
    widget.onAppModeChanged(selected);
    _toast('Mode diubah ke ${selected.label}');
  }

  // ── Settings & Backup Actions ──────────────────────────────────────────────

  Future<void> _editStoreName() async {
    final ctrl = TextEditingController(text: _storeName);
    final saved = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nama Warung / Outlet'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Nama (tampil di struk & laporan WA)',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
    if (saved == null || saved.isEmpty) return;
    await widget.db.setSetting('store_name', saved);
    await _load();
    widget.onDataChanged();
    _toast('Nama outlet diperbarui: $saved');
  }

  Future<void> _backupDatabase() async {
    try {
      final targetPath = p.join(
        Directory.systemTemp.path,
        buildBackupFileName(),
      );
      final file = await exportDatabaseCopy(
        db: widget.db,
        targetPath: targetPath,
      );
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          text: 'Backup Database $_storeName',
        ),
      );
      _toast('Backup siap dibagikan: ${p.basename(file.path)}');
    } catch (e) {
      _toast('Gagal backup: $e');
    }
  }

  Future<void> _restoreDatabase() async {
    final picked = await FilePicker.platform.pickFiles(type: FileType.any);
    final path = picked?.files.single.path;
    if (path == null || !mounted) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Timpa Database Saat Ini?'),
        content: Text(
          'Semua data saat ini akan diganti dengan file:\n${p.basename(path)}\n\nLanjutkan restore?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Ya, Restore'),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    try {
      await widget.onRestoreDatabase(path);
      _toast('Database berhasil di-restore!');
    } catch (e) {
      _toast('Restore gagal: $e');
    }
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    final compact = MediaQuery.sizeOf(context).width < 600;
    Widget segLabel(String text) => compact
        ? FittedBox(fit: BoxFit.scaleDown, child: Text(text, maxLines: 1))
        : Text(text);
    final segButton = SegmentedButton<_WarehouseSubView>(
      showSelectedIcon: !compact,
      style: compact
          ? const ButtonStyle(
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              minimumSize: WidgetStatePropertyAll(Size(0, 36)),
              textStyle: WidgetStatePropertyAll(TextStyle(fontSize: 12)),
              padding: WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: 4),
              ),
            )
          : null,
      segments: _isOutlet
          ? [
              ButtonSegment(
                value: _WarehouseSubView.l0,
                label: segLabel('Stok'),
              ),
              ButtonSegment(
                value: _WarehouseSubView.l2,
                label: segLabel('Menu'),
              ),
              ButtonSegment(
                value: _WarehouseSubView.history,
                label: segLabel('Riwayat'),
              ),
              ButtonSegment(
                value: _WarehouseSubView.settings,
                label: segLabel(compact ? 'Atur' : 'Pengaturan'),
              ),
            ]
          : [
              ButtonSegment(
                value: _WarehouseSubView.l0,
                label: segLabel(compact ? 'L0' : 'Bahan L0'),
              ),
              ButtonSegment(
                value: _WarehouseSubView.l1,
                label: segLabel(compact ? 'L1' : 'Prep L1'),
              ),
              ButtonSegment(
                value: _WarehouseSubView.l2,
                label: segLabel(compact ? 'L2' : 'Menu L2'),
              ),
              ButtonSegment(
                value: _WarehouseSubView.history,
                label: segLabel('Riwayat'),
              ),
              ButtonSegment(
                value: _WarehouseSubView.settings,
                label: segLabel(compact ? 'Atur' : 'Pengaturan'),
              ),
            ],
      selected: {_subView},
      onSelectionChanged: (s) {
        FocusManager.instance.primaryFocus?.unfocus();
        setState(() => _subView = s.first);
        if (s.first == _WarehouseSubView.history) {
          _reloadStockHistory();
        }
      },
    );
    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            compact ? 12 : 16,
            compact ? 8 : 12,
            compact ? 12 : 16,
            8,
          ),
          child: Row(
            children: [
              Expanded(
                child: compact
                    ? segButton
                    : SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: segButton,
                      ),
              ),
              if (_subView == _WarehouseSubView.l0 ||
                  _subView == _WarehouseSubView.l1 ||
                  _subView == _WarehouseSubView.l2) ...[
                const SizedBox(width: 8),
                if (compact)
                  IconButton.filled(
                    tooltip: switch (_subView) {
                      _WarehouseSubView.l0 =>
                        _isOutlet ? 'Tambah Stok' : 'Tambah Bahan L0',
                      _WarehouseSubView.l1 => 'Tambah Prep L1',
                      _ => _isOutlet ? 'Tambah Menu' : 'Tambah Menu L2',
                    },
                    onPressed: switch (_subView) {
                      _WarehouseSubView.l0 =>
                        _isOutlet ? () => _openSimpleStockEditor() : () => _openL0Editor(),
                      _WarehouseSubView.l1 => () => _openL1Editor(),
                      _ =>
                        _isOutlet ? () => _openSimpleMenuEditor() : () => _openL2Editor(),
                    },
                    icon: const Icon(Icons.add, size: 20),
                  )
                else if (_subView == _WarehouseSubView.l0)
                  FilledButton.icon(
                    onPressed: _isOutlet
                        ? () => _openSimpleStockEditor()
                        : () => _openL0Editor(),
                    icon: const Icon(Icons.add, size: 18),
                    label: Text(_isOutlet ? '+ Stok' : '+ Bahan'),
                  )
                else if (_subView == _WarehouseSubView.l1)
                  FilledButton.icon(
                    onPressed: () => _openL1Editor(),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('+ Prep'),
                  )
                else if (_subView == _WarehouseSubView.l2)
                  FilledButton.icon(
                    onPressed: _isOutlet
                        ? () => _openSimpleMenuEditor()
                        : () => _openL2Editor(),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('+ Menu'),
                  ),
              ],
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: switch (_subView) {
            _WarehouseSubView.l0 =>
              _isOutlet ? _buildSimpleStockView() : _buildL0View(),
            _WarehouseSubView.l1 => _buildL1View(),
            _WarehouseSubView.l2 =>
              _isOutlet ? _buildSimpleMenuView() : _buildL2View(),
            _WarehouseSubView.history => _buildStockHistoryView(),
            _WarehouseSubView.settings => _buildSettingsView(),
          },
        ),
      ],
    );
  }

  Widget _buildSimpleStockView() {
    if (_l0Items.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Belum ada stok outlet.\nKetuk tombol + untuk menambah ayam mentah, box sambal, dll.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.grey),
          ),
        ),
      );
    }
    final q = _l0SearchCtrl.text.trim().toLowerCase();
    final filtered = q.isEmpty
        ? _l0Items
        : _l0Items.where((w) => w.name.toLowerCase().contains(q)).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
          child: TextField(
            controller: _l0SearchCtrl,
            decoration: const InputDecoration(
              isDense: true,
              prefixIcon: Icon(Icons.search, size: 18),
              hintText: 'Cari stok (ayam mentah, box sambal, dll)...',
              border: OutlineInputBorder(),
            ),
            onChanged: (_) => setState(() {}),
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            itemCount: filtered.length,
            itemBuilder: (ctx, idx) {
              final w = filtered[idx];
              return Card(
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => _openSimpleStockEditor(w),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                w.name,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${formatQty(w.stockBase)} ${w.baseUnit}',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: w.stockBase <= 0
                                      ? Colors.red
                                      : Theme.of(ctx).colorScheme.primary,
                                ),
                              ),
                              if (w.wacBaseCost > 0)
                                Text(
                                  '${formatRp(w.wacBaseCost.round())}/${w.baseUnit}',
                                  style: Theme.of(ctx).textTheme.bodySmall,
                                ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Kurangi 1',
                          visualDensity: VisualDensity.compact,
                          onPressed: () async {
                            await widget.db.adjustSimpleStock(
                              l0Id: w.id!,
                              delta: -1,
                              note: 'Kurangi cepat',
                            );
                            await _load();
                            widget.onDataChanged();
                          },
                          icon: const Icon(Icons.remove_circle_outline),
                        ),
                        IconButton(
                          tooltip: 'Tambah 1',
                          visualDensity: VisualDensity.compact,
                          onPressed: () async {
                            await widget.db.adjustSimpleStock(
                              l0Id: w.id!,
                              delta: 1,
                              note: 'Tambah cepat',
                            );
                            await _load();
                            widget.onDataChanged();
                          },
                          icon: const Icon(Icons.add_circle_outline),
                        ),
                        const SizedBox(width: 4),
                        FilledButton.tonal(
                          onPressed: () => _openAdjustSimpleStockDialog(w),
                          child: const Text('Update'),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildSimpleMenuView() {
    if (_l2Items.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Belum ada menu.\nKetuk tombol + untuk menambah menu.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.grey),
          ),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: _l2Items.length,
      itemBuilder: (ctx, idx) {
        final m = _l2Items[idx];
        final stockLabels = <String>[
          for (final c in m.components)
            if (c.refType == RefType.l0 && _l0Map.containsKey(c.refId))
              '${_l0Map[c.refId]!.name} ${formatQty(c.qty)} ${_l0Map[c.refId]!.baseUnit}'
            else if (c.refType == RefType.l1 && _l1Map.containsKey(c.refId))
              '${_l1Map[c.refId]!.name} ${formatQty(c.qty)} ${_l1Map[c.refId]!.outputUnit}',
        ];
        return Card(
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            title: Text(
              m.name,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            subtitle: Text(
              stockLabels.isEmpty
                  ? m.category
                  : '${m.category} • Potong: ${stockLabels.join(', ')}',
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  formatRp(m.price),
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: Theme.of(ctx).colorScheme.primary,
                  ),
                ),
                IconButton(
                  tooltip: 'Edit Menu',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _openSimpleMenuEditor(m),
                  icon: const Icon(Icons.edit_outlined, size: 20),
                ),
                IconButton(
                  tooltip: 'Arsipkan Menu',
                  visualDensity: VisualDensity.compact,
                  onPressed: () async {
                    await widget.db.archiveMenuItem(m.id!);
                    await _load();
                    widget.onDataChanged();
                    _toast('Menu ${m.name} diarsipkan');
                  },
                  icon: const Icon(
                    Icons.archive_outlined,
                    size: 20,
                    color: Colors.red,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildL0View() {
    if (_l0Items.isEmpty) {
      return const Center(
        child: Text(
          'Belum ada bahan baku gudang (L0)',
          style: TextStyle(color: Colors.grey),
        ),
      );
    }
    final categories = [
      'Semua',
      ...{for (final w in _l0Items) w.category},
    ];
    final q = _l0SearchCtrl.text.trim().toLowerCase();
    final filtered = _l0Items.where((w) {
      if (_l0Category != 'Semua' && w.category != _l0Category) return false;
      if (q.isNotEmpty && !w.name.toLowerCase().contains(q)) return false;
      return true;
    }).toList();

    final wide = MediaQuery.sizeOf(context).width >= 680;
    final searchField = TextField(
      controller: _l0SearchCtrl,
      decoration: const InputDecoration(
        isDense: true,
        prefixIcon: Icon(Icons.search, size: 18),
        hintText: 'Cari bahan baku...',
        border: OutlineInputBorder(),
      ),
      onChanged: (_) => setState(() {}),
    );
    final categoryChips = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final c in categories)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: FilterChip(
                label: Text(c),
                selected: _l0Category == c,
                onSelected: (_) => setState(() => _l0Category = c),
              ),
            ),
        ],
      ),
    );

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
          child: wide
              ? Row(
                  children: [
                    SizedBox(width: 240, child: searchField),
                    const SizedBox(width: 10),
                    Expanded(child: categoryChips),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    searchField,
                    const SizedBox(height: 6),
                    categoryChips,
                  ],
                ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            itemCount: filtered.length + 1,
            itemBuilder: (ctx, idx) {
              if (idx == 0) {
                return _buildGudangGraphicCard(ctx);
              }
              final w = filtered[idx - 1];
              return Card(
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => _showL0DetailDialog(w),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    w.name,
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  if (w.isLowStock)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: Colors.red.shade100,
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        'MENIPIS',
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.bold,
                                          color: Colors.red.shade900,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  '${formatQty(w.stockBase)} ${w.baseUnit}',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 15,
                                    color: w.isLowStock ? Colors.red : null,
                                  ),
                                ),
                                Text(
                                  'min ${formatQty(w.minAlert)}',
                                  style: const TextStyle(
                                      fontSize: 11, color: Colors.grey),
                                ),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Expanded(
                              child: Text(
                                '${w.category} • 1 ${w.purchaseUnit} = ${formatQty(w.conversion)} ${w.baseUnit} (${formatQty(w.yieldPct)}%) • '
                                'WAC ${formatRp(w.wacBaseCost.round())}/${w.baseUnit}',
                                style: Theme.of(ctx).textTheme.bodySmall,
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilledButton.tonalIcon(
                              onPressed: () => _openPurchaseDialog(w),
                              icon: const Icon(Icons.shopping_cart_outlined,
                                  size: 16),
                              label: const Text('Belanja'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildGudangGraphicCard(BuildContext context) {
    final selectedItem =
        _selectedPriceItemId != null ? _l0Map[_selectedPriceItemId] : null;
    if (selectedItem == null) return const SizedBox.shrink();

    final chrono = _selectedPriceHistory.reversed.toList();
    final latestPrice = chrono.isNotEmpty
        ? _purchaseUnitPriceOf(chrono.last, selectedItem)
        : null;

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Grafik Harga Gudang',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                  ),
                ),
                if (latestPrice != null) ...[
                  const SizedBox(width: 8),
                  Text(
                    '${formatRp(latestPrice)}/${selectedItem.purchaseUnit}',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: Colors.teal.shade800,
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<int>(
              initialValue: selectedItem.id,
              isExpanded: true,
              decoration: const InputDecoration(
                isDense: true,
                contentPadding:
                    EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                border: OutlineInputBorder(),
              ),
              items: [
                for (final w in _l0Items)
                  DropdownMenuItem(
                    value: w.id,
                    child: Text(w.name, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (id) {
                if (id != null) _selectPriceItem(id);
              },
            ),
            const SizedBox(height: 8),
            TrendLineChart(
              height: 130,
              labels: [for (final h in chrono) _shortDate(h.createdAt)],
              series: [
                ChartSeries(
                  values: [
                    for (final h in chrono)
                      _purchaseUnitPriceOf(h, selectedItem),
                  ],
                  color: Colors.teal,
                  fillArea: true,
                ),
              ],
              emptyText: 'Belum ada riwayat belanja.',
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildL1View() {
    if (_l1Items.isEmpty) {
      return const Center(
        child: Text(
          'Belum ada resep prep dapur (L1)',
          style: TextStyle(color: Colors.grey),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: _l1Items.length,
      itemBuilder: (ctx, idx) {
        final r = _l1Items[idx];
        final unitCost = calcSubRecipeUnitCost(r, _l0Map);
        final ingText = r.ingredients
            .map((i) {
              final l0 = _l0Map[i.l0Id];
              return '${l0?.name ?? '#${i.l0Id}'} ${formatQty(i.qtyBase)}${l0?.baseUnit ?? ''}';
            })
            .join(', ');

        return Card(
          margin: const EdgeInsets.only(bottom: 10),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      r.name,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Chip(
                      label: Text(
                        r.trackPrepStock ? 'Batch Tracked' : 'Auto-L0',
                        style: const TextStyle(fontSize: 11),
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Yield: ${formatQty(r.yieldQty)} ${r.outputUnit} • '
                  'HPP: ${formatRp(unitCost.round())}/${r.outputUnit}'
                  '${r.trackPrepStock ? ' • Stok Prep: ${formatQty(r.prepStock)} ${r.outputUnit}' : ''}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    color: Colors.teal,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Bahan: $ingText',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (r.trackPrepStock) ...[
                      FilledButton.icon(
                        onPressed: () => _openCookBatchDialog(r),
                        icon: const Icon(Icons.soup_kitchen, size: 16),
                        label: const Text('Masak +Batch'),
                      ),
                      OutlinedButton(
                        onPressed: () => _openOpnameDialog(
                          refType: RefType.l1,
                          refId: r.id!,
                          name: r.name,
                          unit: r.outputUnit,
                          currentStock: r.prepStock,
                        ),
                        child: const Text('Opname'),
                      ),
                      OutlinedButton(
                        onPressed: () => _openWasteDialog(
                          refType: RefType.l1,
                          refId: r.id!,
                          name: r.name,
                          unit: r.outputUnit,
                        ),
                        child: const Text('Waste'),
                      ),
                    ],
                    IconButton(
                      tooltip: 'Edit',
                      onPressed: () => _openL1Editor(r),
                      icon: const Icon(Icons.edit_outlined),
                    ),
                    IconButton(
                      tooltip: 'Arsipkan',
                      onPressed: () async {
                        await widget.db.archiveSubRecipe(r.id!);
                        await _load();
                        widget.onDataChanged();
                        _toast('${r.name} diarsipkan');
                      },
                      icon: const Icon(Icons.archive_outlined,
                          color: Colors.red),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildL2View() {
    if (_l2Items.isEmpty) {
      return const Center(
        child: Text(
          'Belum ada menu POS (L2)',
          style: TextStyle(color: Colors.grey),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: _l2Items.length,
      itemBuilder: (ctx, idx) {
        final m = _l2Items[idx];
        final hppDi = calcMenuUnitHpp(
          m,
          mode: OrderMode.dineIn,
          l0Map: _l0Map,
          l1Map: _l1Map,
        );
        final hppTa = calcMenuUnitHpp(
          m,
          mode: OrderMode.takeaway,
          l0Map: _l0Map,
          l1Map: _l1Map,
        );
        final mDi = m.price > 0 ? (m.price - hppDi) / m.price * 100 : 0.0;
        final mTa = m.price > 0 ? (m.price - hppTa) / m.price * 100 : 0.0;

        return Card(
          margin: const EdgeInsets.only(bottom: 8),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 6, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${m.name} (${m.category})',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: Text(
                        formatRp(m.price),
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                          color: Theme.of(ctx).colorScheme.primary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Dine-In HPP ${formatRp(hppDi)} (${mDi.toStringAsFixed(0)}%) • '
                        'Takeaway ${formatRp(hppTa)} (${mTa.toStringAsFixed(0)}%) • '
                        '${m.components.length} komp',
                        style: Theme.of(ctx).textTheme.bodySmall,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Edit Menu',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _openL2Editor(m),
                      icon: const Icon(Icons.edit_outlined, size: 20),
                    ),
                    IconButton(
                      tooltip: 'Arsipkan Menu',
                      visualDensity: VisualDensity.compact,
                      onPressed: () async {
                        await widget.db.archiveMenuItem(m.id!);
                        await _load();
                        widget.onDataChanged();
                        _toast('Menu ${m.name} diarsipkan');
                      },
                      icon: const Icon(
                        Icons.archive_outlined,
                        size: 20,
                        color: Colors.red,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  ({String label, Color bg, Color fg}) _movementBadgeStyle(MovementType type) =>
      switch (type) {
        MovementType.purchase => (
            label: 'Belanja',
            bg: Colors.teal.shade100,
            fg: Colors.teal.shade900,
          ),
        MovementType.opname => (
            label: _isOutlet ? 'Update Stok' : 'Opname',
            bg: Colors.indigo.shade100,
            fg: Colors.indigo.shade900,
          ),
        MovementType.waste => (
            label: 'Waste',
            bg: Colors.red.shade100,
            fg: Colors.red.shade900,
          ),
        MovementType.batchIn => (
            label: 'Batch +',
            bg: Colors.purple.shade100,
            fg: Colors.purple.shade900,
          ),
        MovementType.batchOut => (
            label: 'Batch -',
            bg: Colors.deepPurple.shade100,
            fg: Colors.deepPurple.shade900,
          ),
        MovementType.sale => (
            label: 'Penjualan',
            bg: Colors.amber.shade100,
            fg: Colors.amber.shade900,
          ),
        MovementType.voidRestore => (
            label: 'Void +',
            bg: Colors.grey.shade200,
            fg: Colors.grey.shade800,
          ),
      };

  Widget _historyBadge(String text, Color bg, Color fg) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.bold,
            color: fg,
          ),
        ),
      );

  Widget _buildStockHistoryView() {
    var purchaseCount = 0;
    var purchaseSpend = 0;
    var kasKasirTotal = 0;
    var kasOwnerTotal = 0;
    var wasteTotal = 0;
    for (final entry in _stockHistory) {
      final m = entry.movement;
      if (m.movementType == MovementType.purchase) {
        purchaseCount++;
        purchaseSpend += m.totalCost;
        if (m.fundingSource == FundingSource.kasKasir) {
          kasKasirTotal += m.totalCost;
        } else {
          kasOwnerTotal += m.totalCost;
        }
      } else if (m.movementType == MovementType.waste) {
        wasteTotal += m.totalCost;
      }
    }

    final showFundingFilter = _historyType == _StockHistoryType.all ||
        _historyType == _StockHistoryType.purchase;
    final wide = MediaQuery.sizeOf(context).width >= 680;
    final searchField = TextField(
      controller: _historySearchCtrl,
      decoration: InputDecoration(
        isDense: true,
        prefixIcon: const Icon(Icons.search, size: 18),
        hintText: _isOutlet
            ? 'Cari stok atau catatan...'
            : 'Cari bahan, prep, atau catatan...',
        border: const OutlineInputBorder(),
        suffixIcon: _historySearchCtrl.text.isEmpty
            ? null
            : IconButton(
                icon: const Icon(Icons.clear, size: 18),
                onPressed: () {
                  _historySearchCtrl.clear();
                  _reloadStockHistory();
                },
              ),
      ),
      onChanged: (_) => _reloadStockHistory(),
    );
    final filters = Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        DropdownButton<_StockHistoryType>(
          value: _historyType,
          items: [
            const DropdownMenuItem(
              value: _StockHistoryType.all,
              child: Text('Semua Aktivitas'),
            ),
            const DropdownMenuItem(
              value: _StockHistoryType.purchase,
              child: Text('Belanja'),
            ),
            DropdownMenuItem(
              value: _StockHistoryType.opname,
              child: Text(_isOutlet ? 'Update Stok' : 'Opname / Stok'),
            ),
            if (!_isOutlet) ...[
              const DropdownMenuItem(
                value: _StockHistoryType.waste,
                child: Text('Waste'),
              ),
              const DropdownMenuItem(
                value: _StockHistoryType.batch,
                child: Text('Masak Batch'),
              ),
            ],
            const DropdownMenuItem(
              value: _StockHistoryType.sale,
              child: Text('Penjualan & Void'),
            ),
          ],
          onChanged: (v) {
            if (v == null) return;
            setState(() {
              _historyType = v;
              if (v != _StockHistoryType.all &&
                  v != _StockHistoryType.purchase) {
                _historySource = null;
              }
            });
            _reloadStockHistory();
          },
        ),
        DropdownButton<_StockHistoryPeriod>(
          value: _historyPeriod,
          items: const [
            DropdownMenuItem(
              value: _StockHistoryPeriod.today,
              child: Text('Hari Ini'),
            ),
            DropdownMenuItem(
              value: _StockHistoryPeriod.week,
              child: Text('7 Hari'),
            ),
            DropdownMenuItem(
              value: _StockHistoryPeriod.month,
              child: Text('Bulan Ini'),
            ),
            DropdownMenuItem(
              value: _StockHistoryPeriod.all,
              child: Text('Semua Waktu'),
            ),
          ],
          onChanged: (v) {
            if (v == null) return;
            setState(() => _historyPeriod = v);
            _reloadStockHistory();
          },
        ),
        if (showFundingFilter)
          DropdownButton<FundingSource?>(
            value: _historySource,
            items: const [
              DropdownMenuItem(value: null, child: Text('Semua Sumber')),
              DropdownMenuItem(
                value: FundingSource.kasKasir,
                child: Text('Kas Kasir'),
              ),
              DropdownMenuItem(
                value: FundingSource.kasOwner,
                child: Text('Kas Owner'),
              ),
            ],
            onChanged: (v) {
              setState(() => _historySource = v);
              _reloadStockHistory();
            },
          ),
      ],
    );

    final summaryHeadline = switch (_historyType) {
      _StockHistoryType.purchase =>
        '$purchaseCount belanja • Total ${formatRp(purchaseSpend)}',
      _StockHistoryType.waste =>
        '${_stockHistory.length} waste • Total ${formatRp(wasteTotal)}',
      _StockHistoryType.opname =>
        '${_stockHistory.length} ${_isOutlet ? 'update stok' : 'opname / update stok'}',
      _StockHistoryType.batch => '${_stockHistory.length} mutasi masak batch',
      _StockHistoryType.sale =>
        '${_stockHistory.length} mutasi penjualan / void',
      _StockHistoryType.all =>
        '${_stockHistory.length} aktivitas • $purchaseCount belanja • Total ${formatRp(purchaseSpend)}',
    };
    final summaryDetail = showFundingFilter
        ? 'Kas Kasir ${formatRp(kasKasirTotal)} • Kas Owner ${formatRp(kasOwnerTotal)}'
            '${wasteTotal > 0 ? ' • Waste ${formatRp(wasteTotal)}' : ''}'
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(wide ? 16 : 12, 10, wide ? 16 : 12, 6),
          child: wide
              ? Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(width: 240, child: searchField),
                    filters,
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    searchField,
                    const SizedBox(height: 6),
                    filters,
                  ],
                ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          color: Theme.of(context).colorScheme.surfaceContainerLow,
          child: Wrap(
            spacing: 12,
            runSpacing: 4,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                summaryHeadline,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              if (summaryDetail != null)
                Text(
                  summaryDetail,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: _stockHistory.isEmpty
              ? const Center(
                  child: Text(
                    'Belum ada riwayat stok/gudang untuk filter ini.',
                    style: TextStyle(color: Colors.grey),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  itemCount: _stockHistory.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (ctx, idx) {
                    final entry = _stockHistory[idx];
                    final m = entry.movement;
                    final badge = _movementBadgeStyle(m.movementType);
                    final isPurchase = m.movementType == MovementType.purchase;
                    final isWaste = m.movementType == MovementType.waste;
                    final isKasir = m.fundingSource == FundingSource.kasKasir;
                    final sign = m.qtyDelta > 0 ? '+' : '';
                    final qtyText =
                        '$sign${formatQty(m.qtyDelta)} ${entry.baseUnit}'.trim();
                    final l0Item =
                        m.refType == RefType.l0 ? _l0Map[m.refId] : null;

                    return ListTile(
                      onTap: !_isOutlet && l0Item != null
                          ? () => _showL0DetailDialog(l0Item)
                          : null,
                      title: Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            entry.itemName,
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          _historyBadge(badge.label, badge.bg, badge.fg),
                          if (isPurchase && m.fundingSource != null)
                            _historyBadge(
                              isKasir ? 'Kas Kasir' : 'Kas Owner',
                              isKasir
                                  ? Colors.orange.shade100
                                  : Colors.blueGrey.shade100,
                              isKasir
                                  ? Colors.orange.shade900
                                  : Colors.blueGrey.shade900,
                            ),
                        ],
                      ),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isPurchase
                                ? '${formatDateTime(m.createdAt)} • $qtyText '
                                    '(${formatRp(m.unitCost.round())}/${entry.baseUnit})'
                                : '${formatDateTime(m.createdAt)} • $qtyText',
                          ),
                          if (m.note.isNotEmpty)
                            Text(
                              m.note,
                              style: const TextStyle(
                                fontSize: 12,
                                color: Colors.grey,
                              ),
                            ),
                        ],
                      ),
                      trailing: isPurchase
                          ? Text(
                              formatRp(m.totalCost),
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 15,
                              ),
                            )
                          : isWaste && m.totalCost > 0
                              ? Text(
                                  '-${formatRp(m.totalCost)}',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                    color: Colors.red.shade700,
                                  ),
                                )
                              : Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      qtyText,
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 14,
                                        color: m.qtyDelta > 0
                                            ? Colors.teal.shade700
                                            : (m.qtyDelta < 0
                                                ? Colors.deepOrange.shade700
                                                : Colors.grey),
                                      ),
                                    ),
                                    if (m.totalCost > 0)
                                      Text(
                                        formatRp(m.totalCost),
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: Colors.grey,
                                        ),
                                      ),
                                  ],
                                ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _settingsRow({
    required IconData icon,
    Widget? leading,
    required String title,
    required String subtitle,
    required Widget action,
    required bool compact,
  }) {
    if (!compact) {
      return ListTile(
        leading: leading ?? Icon(icon),
        title: Text(title),
        subtitle: Text(subtitle),
        trailing: action,
      );
    }
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              leading ?? Icon(icon, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 10),
          Align(alignment: Alignment.centerRight, child: action),
        ],
      ),
    );
  }

  Widget _buildSettingsView() {
    final compact = MediaQuery.sizeOf(context).width < 520;
    return ListView(
      padding: EdgeInsets.all(compact ? 12 : 16),
      children: [
        Card(
          child: Column(
            children: [
              _settingsRow(
                icon: Icons.storefront,
                leading: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: Image.asset('assets/logo.png', width: 28, height: 28),
                ),
                title: 'Nama Outlet / Warung',
                subtitle: _storeName,
                action: OutlinedButton(
                  onPressed: _editStoreName,
                  child: const Text('Ubah'),
                ),
                compact: compact,
              ),
              const Divider(height: 1),
              _settingsRow(
                icon: _isOutlet ? Icons.inventory_2_outlined : Icons.warehouse_outlined,
                title: 'Mode Perangkat',
                subtitle: _isOutlet
                    ? 'Outlet (Stok & menu sederhana)'
                    : 'Kitchen Center (Gudang lengkap L0/L1/L2)',
                action: OutlinedButton(
                  onPressed: _switchAppModeDialog,
                  child: const Text('Ganti'),
                ),
                compact: compact,
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Column(
            children: [
              _settingsRow(
                icon: Icons.backup_outlined,
                title: 'Backup Database (.db)',
                subtitle:
                    'Simpan salinan database SQLite ke Google Drive / WhatsApp / folder lokal',
                action: FilledButton.icon(
                  onPressed: _backupDatabase,
                  icon: const Icon(Icons.share, size: 18),
                  label: const Text('Backup'),
                ),
                compact: compact,
              ),
              const Divider(height: 1),
              _settingsRow(
                icon: Icons.restore_page_outlined,
                title: 'Restore Database (.db)',
                subtitle:
                    'Pulihkan data dari file backup SiAyam (divalidasi otomatis sebelum menimpa)',
                action: OutlinedButton.icon(
                  onPressed: _restoreDatabase,
                  icon: const Icon(Icons.folder_open, size: 18),
                  label: const Text('Restore'),
                ),
                compact: compact,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
