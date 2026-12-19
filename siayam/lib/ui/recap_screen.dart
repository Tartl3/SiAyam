import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/format.dart';
import '../core/receipt_text.dart';
import '../data/app_db.dart';
import '../data/models.dart';
import 'charts.dart';

enum RecapRange { day, yesterday, week, month, year }

enum _ItemMetric { qty, revenue, profit }

const _weekdayLabels = ['Sen', 'Sel', 'Rab', 'Kam', 'Jum', 'Sab', 'Min'];
const _monthLabels = [
  'Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun',
  'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des',
];

List<SalesTrendPoint> buildSalesTrendPoints(
  List<({int paidAt, int revenue, int profit})> series, {
  required RecapRange range,
  List<({int paidAt, int revenue, int profit})> extraSeries = const [],
  DateTime? now,
}) {
  final ref = now ?? DateTime.now();
  switch (range) {
    case RecapRange.day:
    case RecapRange.yesterday:
      final rev = List.filled(24, 0);
      final prof = List.filled(24, 0);
      var minH = 8;
      var maxH = range == RecapRange.yesterday ? 20 : math.max(ref.hour, 18);
      for (final s in series) {
        final h = DateTime.fromMillisecondsSinceEpoch(s.paidAt).hour;
        rev[h] += s.revenue;
        prof[h] += s.profit;
        if (h < minH) minH = h;
        if (h > maxH) maxH = h;
      }
      for (final s in extraSeries) {
        final h = DateTime.fromMillisecondsSinceEpoch(s.paidAt).hour;
        if (h < minH) minH = h;
        if (h > maxH) maxH = h;
      }
      if (series.isEmpty && extraSeries.isEmpty) {
        minH = 8;
        maxH = 20;
      }
      minH = minH.clamp(0, 22);
      maxH = math.max(maxH, minH + 1).clamp(1, 23);
      return [
        for (var h = minH; h <= maxH; h++)
          SalesTrendPoint(
            label: '${h < 10 ? '0$h' : '$h'}:00',
            revenue: rev[h],
            profit: prof[h],
          ),
      ];
    case RecapRange.week:
      final rev = List.filled(7, 0);
      final prof = List.filled(7, 0);
      for (final s in series) {
        final idx = DateTime.fromMillisecondsSinceEpoch(s.paidAt).weekday - 1;
        rev[idx] += s.revenue;
        prof[idx] += s.profit;
      }
      return [
        for (var i = 0; i < 7; i++)
          SalesTrendPoint(
            label: _weekdayLabels[i],
            revenue: rev[i],
            profit: prof[i],
          ),
      ];
    case RecapRange.month:
      final daysInMonth = DateTime(ref.year, ref.month + 1, 0).day;
      final rev = List.filled(daysInMonth + 1, 0);
      final prof = List.filled(daysInMonth + 1, 0);
      var endDay = math.max(ref.day, 2);
      for (final s in series) {
        final d = DateTime.fromMillisecondsSinceEpoch(s.paidAt).day;
        if (d >= 1 && d <= daysInMonth) {
          rev[d] += s.revenue;
          prof[d] += s.profit;
          if (d > endDay) endDay = d;
        }
      }
      endDay = endDay.clamp(2, daysInMonth);
      return [
        for (var d = 1; d <= endDay; d++)
          SalesTrendPoint(label: '$d', revenue: rev[d], profit: prof[d]),
      ];
    case RecapRange.year:
      final rev = List.filled(12, 0);
      final prof = List.filled(12, 0);
      for (final s in series) {
        final idx = DateTime.fromMillisecondsSinceEpoch(s.paidAt).month - 1;
        rev[idx] += s.revenue;
        prof[idx] += s.profit;
      }
      return [
        for (var i = 0; i < 12; i++)
          SalesTrendPoint(
            label: _monthLabels[i],
            revenue: rev[i],
            profit: prof[i],
          ),
      ];
  }
}

List<int> buildHourlyComparisonRevenue(
  List<({int paidAt, int revenue, int profit})> series,
  List<SalesTrendPoint> basePoints,
) {
  final byHour = List.filled(24, 0);
  for (final s in series) {
    final h = DateTime.fromMillisecondsSinceEpoch(s.paidAt).hour;
    byHour[h] += s.revenue;
  }
  return [
    for (final p in basePoints)
      byHour[int.tryParse(p.label.split(':').first) ?? 0],
  ];
}

class RecapScreen extends StatefulWidget {
  const RecapScreen({
    super.key,
    required this.db,
    required this.refreshTick,
  });

  final AppDb db;
  final int refreshTick;

  @override
  State<RecapScreen> createState() => _RecapScreenState();
}

class _RecapScreenState extends State<RecapScreen> {
  RecapRange _range = RecapRange.day;
  _ItemMetric _metric = _ItemMetric.qty;
  bool _loading = true;

  SalesRecap? _recap;
  List<SalesTrendPoint> _trendPoints = const [];
  List<int> _yesterdayTrendValues = const [];
  int _yesterdayTotalRevenue = 0;
  ShiftSummary? _shift;
  List<DailySalesRecap> _dailyHistory = const [];
  bool _dailyHistoryExpanded = false;
  List<ExpenseRecord> _expenses = const [];
  FundingSource? _opexSource;
  bool _opexAllTime = false;
  bool _opexExpanded = false;
  final _opexSearchCtrl = TextEditingController();
  String _storeName = 'SiAyam';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _opexSearchCtrl.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant RecapScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshTick != widget.refreshTick ||
        oldWidget.db != widget.db) {
      _load();
    }
  }

  (int, int, String) _computeBounds() {
    final now = DateTime.now();
    final end = DateTime(now.year, now.month, now.day, 23, 59, 59, 999);
    final todayStart = DateTime(now.year, now.month, now.day);
    return switch (_range) {
      RecapRange.day => (
          todayStart.millisecondsSinceEpoch,
          end.millisecondsSinceEpoch,
          'Hari Ini (${formatDate(now.millisecondsSinceEpoch)})',
        ),
      RecapRange.yesterday => () {
          final y = todayStart.subtract(const Duration(days: 1));
          final yEnd = DateTime(y.year, y.month, y.day, 23, 59, 59, 999);
          return (
            y.millisecondsSinceEpoch,
            yEnd.millisecondsSinceEpoch,
            'Kemarin (${formatDate(y.millisecondsSinceEpoch)})',
          );
        }(),
      RecapRange.week => (
          todayStart
              .subtract(Duration(days: now.weekday - 1))
              .millisecondsSinceEpoch,
          end.millisecondsSinceEpoch,
          'Minggu Ini',
        ),
      RecapRange.month => (
          DateTime(now.year, now.month, 1).millisecondsSinceEpoch,
          end.millisecondsSinceEpoch,
          'Bulan Ini',
        ),
      RecapRange.year => (
          DateTime(now.year, 1, 1).millisecondsSinceEpoch,
          end.millisecondsSinceEpoch,
          'Tahun ${now.year}',
        ),
    };
  }

  Future<void> _reloadExpenses() async {
    final (startMs, endMs, _) = _computeBounds();
    final expenses = await widget.db.listExpenses(
      fundingSource: _opexSource,
      search: _opexSearchCtrl.text,
      startMs: _opexAllTime ? null : startMs,
      endMs: _opexAllTime ? null : endMs,
    );
    if (!mounted) return;
    setState(() => _expenses = expenses);
  }

  Future<void> _load() async {
    final (startMs, endMs, _) = _computeBounds();
    final recap = await widget.db.getSalesRecap(startMs: startMs, endMs: endMs);
    final series =
        await widget.db.listPaidOrderSeries(startMs: startMs, endMs: endMs);

    List<({int paidAt, int revenue, int profit})> yesterdaySeries = const [];
    if (_range == RecapRange.day) {
      final now = DateTime.now();
      final yStart = DateTime(now.year, now.month, now.day)
          .subtract(const Duration(days: 1));
      final yEnd =
          DateTime(yStart.year, yStart.month, yStart.day, 23, 59, 59, 999);
      yesterdaySeries = await widget.db.listPaidOrderSeries(
        startMs: yStart.millisecondsSinceEpoch,
        endMs: yEnd.millisecondsSinceEpoch,
      );
    }

    final trend = buildSalesTrendPoints(
      series,
      range: _range,
      extraSeries: yesterdaySeries,
    );
    final yesterdayValues = _range == RecapRange.day
        ? buildHourlyComparisonRevenue(yesterdaySeries, trend)
        : const <int>[];
    final yesterdayTotal =
        yesterdaySeries.fold(0, (sum, s) => sum + s.revenue);

    final shift = await widget.db.getShiftSummary();
    final dailyHistory = await widget.db.listDailySalesRecaps();
    final expenses = await widget.db.listExpenses(
      fundingSource: _opexSource,
      search: _opexSearchCtrl.text,
      startMs: _opexAllTime ? null : startMs,
      endMs: _opexAllTime ? null : endMs,
    );
    final storeName = (await widget.db.getSetting('store_name')) ?? 'SiAyam';
    if (!mounted) return;
    setState(() {
      _recap = recap;
      _trendPoints = trend;
      _yesterdayTrendValues = yesterdayValues;
      _yesterdayTotalRevenue = yesterdayTotal;
      _shift = shift;
      _dailyHistory = dailyHistory;
      _expenses = expenses;
      _storeName = storeName;
      _loading = false;
    });
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _editOpeningCash() async {
    final current = _shift?.session.openingCash ?? 0;
    final ctrl = TextEditingController(text: current > 0 ? '$current' : '');
    final saved = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Modal Awal Kasir (Rp)'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: const InputDecoration(
            labelText: 'Uang modal awal di laci',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(ctx, int.tryParse(ctrl.text.trim()) ?? 0),
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
    if (saved == null) return;
    await widget.db.updateOpeningCash(saved);
    await _load();
    _toast('Modal awal diperbarui: ${formatRp(saved)}');
  }

  Future<bool> _addExpenseDialog() async {
    final catCtrl = TextEditingController(text: 'Gas / Es Batu / Operasional');
    final amtCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    var source = FundingSource.kasKasir;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('Catat Biaya Operasional (OPEX)'),
          content: SizedBox(
            width: 360,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: catCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Kategori (Listrik, Gas, Gaji, dll)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: amtCtrl,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                      labelText: 'Nominal (Rp)',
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
                      labelText: 'Catatan (opsional)',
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
                final amt = int.tryParse(amtCtrl.text.trim()) ?? 0;
                if (amt <= 0 || catCtrl.text.trim().isEmpty) return;
                Navigator.pop(ctx, true);
              },
              child: const Text('Simpan'),
            ),
          ],
        ),
      ),
    );

    final cat = catCtrl.text.trim();
    final amt = int.tryParse(amtCtrl.text.trim()) ?? 0;
    final note = noteCtrl.text.trim();

    if (ok != true || amt <= 0) return false;
    await widget.db.recordExpense(
      category: cat,
      amount: amt,
      fundingSource: source,
      note: note,
    );
    await _load();
    _toast('Biaya $cat (${formatRp(amt)}) tercatat');
    return true;
  }

  Future<void> _closeShiftDialog() async {
    final initialShift = _shift;
    if (initialShift == null) return;
    var currentShift = initialShift;
    final actualCtrl = TextEditingController(text: '${currentShift.expectedCash}');
    final noteCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) {
          final expected = currentShift.expectedCash;
          return AlertDialog(
            title: const Text('Tutup Shift Kasir'),
            content: SizedBox(
              width: 400,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (currentShift.openBillsCount > 0)
                      Container(
                        padding: const EdgeInsets.all(10),
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                          color: Colors.orange.shade100,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          'Peringatan: masih ada ${currentShift.openBillsCount} Open Bill yang belum dibayar!',
                          style: TextStyle(
                            color: Colors.orange.shade900,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    Text('Modal Awal: ${formatRp(currentShift.session.openingCash)}'),
                    Text('Penjualan Tunai: ${formatRp(currentShift.cashSales)}'),
                    if (currentShift.cashRefunds > 0)
                      Text('Refund Tunai: -${formatRp(currentShift.cashRefunds)}'),
                    Text(
                      'Belanja & OPEX Laci: -${formatRp(currentShift.cashDrawerPurchases + currentShift.cashDrawerOpex)}',
                    ),
                    const Divider(),
                    Text(
                      'Estimasi Kas Laci: ${formatRp(expected)}',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                    Text('QRIS Shift: ${formatRp(currentShift.qrisNetSales)}'),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.brown.shade50,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.brown.shade200),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  currentShift.shiftExpenses.isEmpty
                                      ? 'Daftar OPEX Shift (0)'
                                      : 'Daftar OPEX Shift (${currentShift.shiftExpenses.length} • ${formatRp(currentShift.totalShiftOpex)})',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12.5,
                                    color: Colors.brown.shade900,
                                  ),
                                ),
                              ),
                              TextButton.icon(
                                style: TextButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                ),
                                onPressed: () async {
                                  final prevExpected = currentShift.expectedCash;
                                  final added = await _addExpenseDialog();
                                  if (!added) return;
                                  final refreshed =
                                      await widget.db.getShiftSummary();
                                  if (!ctx.mounted) return;
                                  setDlg(() {
                                    if (actualCtrl.text.trim() ==
                                        '$prevExpected') {
                                      actualCtrl.text =
                                          '${refreshed.expectedCash}';
                                    }
                                    currentShift = refreshed;
                                  });
                                },
                                icon: const Icon(Icons.add, size: 16),
                                label: const Text('+ OPEX'),
                              ),
                            ],
                          ),
                          if (currentShift.shiftExpenses.isEmpty)
                            Text(
                              'Belum ada biaya OPEX dicatat pada shift ini.',
                              style: Theme.of(ctx).textTheme.bodySmall,
                            )
                          else ...[
                            const Divider(height: 10),
                            for (final e in currentShift.shiftExpenses)
                              Padding(
                                padding: const EdgeInsets.symmetric(vertical: 2),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        '• ${e.category} '
                                        '(${e.fundingSource == FundingSource.kasKasir ? 'Kas Kasir' : 'Kas Owner'})'
                                        '${e.note.isEmpty ? '' : ' — ${e.note}'}',
                                        style: const TextStyle(fontSize: 12),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      formatRp(e.amount),
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: actualCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: const InputDecoration(
                        labelText: 'Uang Fisik di Laci (Rp)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 4),
                    ListenableBuilder(
                      listenable: actualCtrl,
                      builder: (_, _) {
                        final actual = int.tryParse(actualCtrl.text.trim()) ?? 0;
                        final diff = actual - expected;
                        return Text(
                          'Selisih: ${diff >= 0 ? '+' : ''}${formatRp(diff)}',
                          style: Theme.of(ctx).textTheme.bodySmall,
                        );
                      },
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: noteCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Catatan Tutup Shift (opsional)',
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
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Tutup Shift'),
              ),
            ],
          );
        },
      ),
    );

    final actual = int.tryParse(actualCtrl.text.trim()) ?? 0;
    final note = noteCtrl.text.trim();

    if (ok != true) return;
    await widget.db.closeSession(actualCash: actual, note: note);
    await _load();
    _toast('Shift ditutup. Shift baru siap digunakan.');
  }

  Future<void> _copyWhatsAppReport() async {
    final recap = _recap;
    final shift = _shift;
    if (recap == null || shift == null) return;
    final (startMs, endMs, label) = _computeBounds();
    final periodExpenses = await widget.db.listExpenses(
      startMs: startMs,
      endMs: endMs,
      limit: 500,
    );
    final text = buildWhatsAppReportText(
      storeName: _storeName,
      periodLabel: label,
      recap: recap,
      shift: shift,
      expenses: periodExpenses,
    );
    await Clipboard.setData(ClipboardData(text: text));
    _toast('Laporan WhatsApp ($label) disalin ke clipboard');
  }

  @override
  Widget build(BuildContext context) {
    if (_loading || _recap == null || _shift == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final recap = _recap!;
    final shift = _shift!;
    final compact = MediaQuery.sizeOf(context).width < 600;
    final pagePad = compact ? 12.0 : 16.0;

    return ListView(
      padding: EdgeInsets.all(pagePad),
      children: [
        // Header + Timeframe Switcher + WA Copy
        Wrap(
          spacing: 12,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: compact ? double.infinity : null,
              child: SegmentedButton<RecapRange>(
                showSelectedIcon: !compact,
                style: compact
                    ? const ButtonStyle(
                        visualDensity: VisualDensity.compact,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        minimumSize: WidgetStatePropertyAll(Size(0, 36)),
                        textStyle:
                            WidgetStatePropertyAll(TextStyle(fontSize: 12)),
                        padding: WidgetStatePropertyAll(
                          EdgeInsets.symmetric(horizontal: 4),
                        ),
                      )
                    : null,
                segments: [
                  ButtonSegment(
                    value: RecapRange.day,
                    label: compact
                        ? const FittedBox(
                            fit: BoxFit.scaleDown, child: Text('Hari'))
                        : const Text('Hari Ini'),
                  ),
                  ButtonSegment(
                    value: RecapRange.yesterday,
                    label: compact
                        ? const FittedBox(
                            fit: BoxFit.scaleDown, child: Text('Kemarin'))
                        : const Text('Kemarin'),
                  ),
                  ButtonSegment(
                    value: RecapRange.week,
                    label: compact
                        ? const FittedBox(
                            fit: BoxFit.scaleDown, child: Text('Minggu'))
                        : const Text('Minggu Ini'),
                  ),
                  ButtonSegment(
                    value: RecapRange.month,
                    label: compact
                        ? const FittedBox(
                            fit: BoxFit.scaleDown, child: Text('Bulan'))
                        : const Text('Bulan Ini'),
                  ),
                  ButtonSegment(
                    value: RecapRange.year,
                    label: compact
                        ? const FittedBox(
                            fit: BoxFit.scaleDown, child: Text('Tahun'))
                        : const Text('Tahun'),
                  ),
                ],
                selected: {_range},
                onSelectionChanged: (s) {
                  setState(() => _range = s.first);
                  _load();
                },
              ),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton.icon(
                  onPressed: _addExpenseDialog,
                  icon: const Icon(Icons.add_card, size: 18),
                  label: Text(compact ? '+ OPEX' : '+ Biaya OPEX'),
                ),
                FilledButton.icon(
                  onPressed: _copyWhatsAppReport,
                  icon: const Icon(Icons.copy, size: 18),
                  label: Text(compact ? 'Laporan WA' : 'Copy Laporan WA'),
                ),
                IconButton(
                  visualDensity: compact ? VisualDensity.compact : null,
                  tooltip: 'Refresh',
                  onPressed: _load,
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
          ],
        ),
        SizedBox(height: compact ? 12 : 16),

        // Shift & Cash Drawer Card
        Card(
          child: Padding(
            padding: EdgeInsets.all(compact ? 12 : 16),
            child: Wrap(
              spacing: 16,
              runSpacing: 10,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        const Text(
                          'Laci Kasir Shift Aktif',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        if (shift.openBillsCount > 0)
                          Chip(
                            label: Text(
                              '${shift.openBillsCount} Open Bill',
                              style: const TextStyle(fontSize: 12),
                            ),
                            backgroundColor: Colors.orange.shade100,
                            visualDensity: VisualDensity.compact,
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Modal Awal: ${formatRp(shift.session.openingCash)}  •  '
                      'Tunai Masuk: ${formatRp(shift.cashSales)}  •  '
                      'Refund: ${formatRp(shift.cashRefunds)}  •  '
                      'Kas Keluar: ${formatRp(shift.cashDrawerPurchases + shift.cashDrawerOpex)}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Column(
                      crossAxisAlignment: compact
                          ? CrossAxisAlignment.start
                          : CrossAxisAlignment.end,
                      children: [
                        const Text('Estimasi Kas Laci',
                            style: TextStyle(fontSize: 11)),
                        Text(
                          formatRp(shift.expectedCash),
                          style: TextStyle(
                            fontSize: compact ? 18 : 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          'QRIS Shift: ${formatRp(shift.qrisNetSales)}',
                          style: const TextStyle(
                              fontSize: 12, color: Colors.blueGrey),
                        ),
                      ],
                    ),
                    OutlinedButton(
                      onPressed: _editOpeningCash,
                      child: const Text('Modal Awal'),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: _closeShiftDialog,
                      icon: const Icon(Icons.lock_clock, size: 18),
                      label: const Text('Tutup Kasir'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        SizedBox(height: compact ? 12 : 16),

        // KPI Summary Grid (2-col + full-width Net Cash on phones; auto-wrap on tablets)
        LayoutBuilder(
          builder: (_, constraints) {
            final gap = compact ? 8.0 : 12.0;
            final twoCol = constraints.maxWidth < 560;
            final cardW = twoCol ? (constraints.maxWidth - gap) / 2 : 250.0;
            final fullW = twoCol ? constraints.maxWidth : 250.0;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                _kpiCard(
                  'Omzet Bersih',
                  formatRp(recap.netRevenue),
                  '${recap.orderCount} lunas • Tunai ${formatRp(recap.cashRevenue)} • QRIS ${formatRp(recap.qrisRevenue)}',
                  Colors.deepOrange,
                  width: cardW,
                  compact: twoCol,
                ),
                _kpiCard(
                  'Omzet Kotor & Diskon',
                  formatRp(recap.grossRevenue),
                  'Total Diskon: -${formatRp(recap.totalDiscount)}',
                  Colors.indigo,
                  width: cardW,
                  compact: twoCol,
                ),
                _kpiCard(
                  'Belanja Gudang & OPEX',
                  formatRp(recap.warehouseSpend + recap.opexTotal),
                  'Gudang ${formatRp(recap.warehouseSpend)} • OPEX ${formatRp(recap.opexTotal)}',
                  Colors.brown,
                  width: cardW,
                  compact: twoCol,
                ),
                _kpiCard(
                  'Gross Profit (${recap.grossMarginPct.toStringAsFixed(1)}%)',
                  formatRp(recap.grossProfit),
                  'HPP Terpakai: ${formatRp(recap.totalHpp)} • Waste: ${formatRp(recap.wasteCost)}',
                  Colors.teal,
                  width: cardW,
                  compact: twoCol,
                ),
                _kpiCard(
                  'Net Cash Flow',
                  formatRp(recap.netCash),
                  'Omzet Bersih − Belanja Gudang − OPEX',
                  recap.netCash >= 0 ? Colors.green : Colors.red,
                  width: fullW,
                  compact: twoCol,
                ),
              ],
            );
          },
        ),
        SizedBox(height: compact ? 14 : 20),

        // Sales & Profit Trend Line Graph (with Yesterday comparison on Hari Ini)
        _buildTrendCard(compact: compact),
        SizedBox(height: compact ? 12 : 16),

        // Ranked Menu Item Breakdown (Native Flutter Proportion Bars)
        Card(
          child: Padding(
            padding: EdgeInsets.all(compact ? 12 : 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Rekap Penjualan Per Item Menu',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          'Omzet per item sebelum diskon nota',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                    SegmentedButton<_ItemMetric>(
                      segments: const [
                        ButtonSegment(
                            value: _ItemMetric.qty, label: Text('Qty')),
                        ButtonSegment(
                            value: _ItemMetric.revenue, label: Text('Omzet')),
                        ButtonSegment(
                            value: _ItemMetric.profit, label: Text('Profit')),
                      ],
                      selected: {_metric},
                      onSelectionChanged: (s) =>
                          setState(() => _metric = s.first),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                _buildItemRanking(recap.itemRecaps),
              ],
            ),
          ),
        ),
        SizedBox(height: compact ? 12 : 16),

        // Daily Sales Recap History (All-time day-by-day summary)
        _buildDailyHistoryCard(compact: compact),
        SizedBox(height: compact ? 12 : 16),

        // OPEX History Card (Transparency across both Outlet & Kitchen Center)
        _buildOpexHistoryCard(compact: compact),

        // Low-Stock Alerts
        if (recap.lowStockItems.isNotEmpty) ...[
          const SizedBox(height: 16),
          Card(
            color: Colors.red.shade50,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Peringatan Stok Menipis (${recap.lowStockItems.length})',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: Colors.red.shade900,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final w in recap.lowStockItems)
                        Chip(
                          label: Text(
                            '${w.name}: ${formatQty(w.stockBase)} ${w.baseUnit}',
                          ),
                          backgroundColor: Colors.white,
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  String _formatDayHeader(int dayStartMs) {
    final d = DateTime.fromMillisecondsSinceEpoch(dayStartMs);
    return '${_weekdayLabels[d.weekday - 1]}, ${formatDate(dayStartMs)}';
  }

  Widget _detailRow(String label, String value, {bool bold = false, Color? color}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontWeight: bold ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            value,
            style: TextStyle(
              fontWeight: bold ? FontWeight.bold : FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openDailyRecapDetail(DailySalesRecap day) async {
    final fullRecap = await widget.db.getSalesRecap(
      startMs: day.dayStartMs,
      endMs: day.dayEndMs,
    );
    final dayExpenses = await widget.db.listExpenses(
      startMs: day.dayStartMs,
      endMs: day.dayEndMs,
      limit: 500,
    );
    if (!mounted) return;
    final dateLabel = _formatDayHeader(day.dayStartMs);

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Rekap Harian — $dateLabel'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _detailRow('Transaksi Lunas', '${fullRecap.orderCount}'),
                _detailRow('Omzet Kotor', formatRp(fullRecap.grossRevenue)),
                if (fullRecap.totalDiscount > 0)
                  _detailRow('Diskon', '-${formatRp(fullRecap.totalDiscount)}'),
                _detailRow(
                  'Omzet Bersih',
                  formatRp(fullRecap.netRevenue),
                  bold: true,
                ),
                _detailRow(
                  '  Tunai / QRIS',
                  '${formatRp(fullRecap.cashRevenue)} / ${formatRp(fullRecap.qrisRevenue)}',
                ),
                _detailRow('HPP Terpakai', formatRp(fullRecap.totalHpp)),
                _detailRow(
                  'Gross Profit (${fullRecap.grossMarginPct.toStringAsFixed(1)}%)',
                  formatRp(fullRecap.grossProfit),
                  color: Colors.teal.shade800,
                ),
                const Divider(height: 16),
                _detailRow('Belanja Gudang', formatRp(fullRecap.warehouseSpend)),
                _detailRow('Biaya OPEX', formatRp(fullRecap.opexTotal)),
                if (fullRecap.wasteCost > 0)
                  _detailRow('Waste / Rusak', formatRp(fullRecap.wasteCost)),
                const Divider(height: 16),
                _detailRow(
                  'Net Cash Flow',
                  formatRp(fullRecap.netCash),
                  bold: true,
                  color: fullRecap.netCash >= 0
                      ? Colors.green.shade800
                      : Colors.red.shade800,
                ),
                if (fullRecap.itemRecaps.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  const Text(
                    'Menu Terjual',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  const SizedBox(height: 4),
                  for (final item in fullRecap.itemRecaps)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${item.qtySold}x ${item.menuName}',
                              style: const TextStyle(fontSize: 12.5),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            formatRp(item.grossRevenue),
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
                if (dayExpenses.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  const Text(
                    'Biaya OPEX',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  const SizedBox(height: 4),
                  for (final e in dayExpenses)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text(
                              '• ${e.category} '
                              '(${e.fundingSource == FundingSource.kasKasir ? 'Kas Kasir' : 'Kas Owner'})'
                              '${e.note.isEmpty ? '' : ' — ${e.note}'}',
                              style: const TextStyle(fontSize: 12.5),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            formatRp(e.amount),
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          FilledButton.tonalIcon(
            onPressed: () async {
              final text = buildWhatsAppReportText(
                storeName: _storeName,
                periodLabel: dateLabel,
                recap: fullRecap,
                expenses: dayExpenses,
              );
              await Clipboard.setData(ClipboardData(text: text));
              _toast('Laporan WhatsApp ($dateLabel) disalin ke clipboard');
            },
            icon: const Icon(Icons.copy, size: 18),
            label: const Text('Copy Laporan WA'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Tutup'),
          ),
        ],
      ),
    );
  }

  Widget _buildDailyHistoryCard({bool compact = false}) {
    var totalNet = 0;
    var totalProfit = 0;
    for (final d in _dailyHistory) {
      totalNet += d.netRevenue;
      totalProfit += d.grossProfit;
    }

    const previewLimit = 7;
    final visible =
        _dailyHistoryExpanded || _dailyHistory.length <= previewLimit
            ? _dailyHistory
            : _dailyHistory.take(previewLimit).toList();

    final now = DateTime.now();
    final todayStartMs = DateTime(now.year, now.month, now.day)
        .millisecondsSinceEpoch;
    final yesterdayStartMs = DateTime(now.year, now.month, now.day)
        .subtract(const Duration(days: 1))
        .millisecondsSinceEpoch;

    return Card(
      child: Padding(
        padding: EdgeInsets.all(compact ? 12 : 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Riwayat Rekap Harian',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
            Text(
              '${_dailyHistory.length} hari • Total Omzet ${formatRp(totalNet)} • '
              'Gross Profit ${formatRp(totalProfit)}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            if (visible.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(
                  child: Text(
                    'Belum ada riwayat rekap penjualan harian.',
                    style: TextStyle(color: Colors.grey),
                  ),
                ),
              )
            else ...[
              const Divider(height: 1),
              for (var i = 0; i < visible.length; i++) ...[
                if (i > 0) const Divider(height: 1),
                Builder(
                  builder: (_) {
                    final d = visible[i];
                    final tag = d.dayStartMs == todayStartMs
                        ? ('Hari Ini', Colors.deepOrange)
                        : d.dayStartMs == yesterdayStartMs
                            ? ('Kemarin', Colors.blueGrey)
                            : null;
                    final outflow = d.warehouseSpend + d.opexTotal;
                    return InkWell(
                      onTap: () => _openDailyRecapDetail(d),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        _formatDayHeader(d.dayStartMs),
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                      if (tag != null)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: tag.$2.withAlpha(30),
                                            borderRadius:
                                                BorderRadius.circular(4),
                                          ),
                                          child: Text(
                                            tag.$1,
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.bold,
                                              color: tag.$2,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${d.orderCount} lunas • Tunai ${formatRp(d.cashRevenue)} • QRIS ${formatRp(d.qrisRevenue)}',
                                    style:
                                        Theme.of(context).textTheme.bodySmall,
                                  ),
                                  Text(
                                    'Profit ${formatRp(d.grossProfit)} (${d.grossMarginPct.toStringAsFixed(0)}%) • '
                                    'Keluar ${formatRp(outflow)} • Net ${formatRp(d.netCash)}',
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall
                                        ?.copyWith(color: Colors.black54),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              formatRp(d.netRevenue),
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                              ),
                            ),
                            const SizedBox(width: 2),
                            const Icon(
                              Icons.chevron_right,
                              size: 18,
                              color: Colors.black45,
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ],
              if (_dailyHistory.length > previewLimit)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => setState(
                      () => _dailyHistoryExpanded = !_dailyHistoryExpanded,
                    ),
                    child: Text(
                      _dailyHistoryExpanded
                          ? 'Tampilkan ringkas'
                          : 'Lihat semua (${_dailyHistory.length} hari)',
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildOpexHistoryCard({bool compact = false}) {
    var total = 0;
    var kasirTotal = 0;
    var ownerTotal = 0;
    for (final e in _expenses) {
      total += e.amount;
      if (e.fundingSource == FundingSource.kasKasir) {
        kasirTotal += e.amount;
      } else {
        ownerTotal += e.amount;
      }
    }

    const previewLimit = 5;
    final visible = _opexExpanded || _expenses.length <= previewLimit
        ? _expenses
        : _expenses.take(previewLimit).toList();

    final searchField = TextField(
      controller: _opexSearchCtrl,
      decoration: InputDecoration(
        isDense: true,
        prefixIcon: const Icon(Icons.search, size: 18),
        hintText: 'Cari kategori atau catatan OPEX...',
        border: const OutlineInputBorder(),
        suffixIcon: _opexSearchCtrl.text.isEmpty
            ? null
            : IconButton(
                icon: const Icon(Icons.clear, size: 18),
                onPressed: () {
                  _opexSearchCtrl.clear();
                  _reloadExpenses();
                },
              ),
      ),
      onChanged: (_) => _reloadExpenses(),
    );

    final chips = Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ChoiceChip(
          label: const Text('Semua'),
          visualDensity: VisualDensity.compact,
          selected: _opexSource == null,
          onSelected: (_) {
            setState(() => _opexSource = null);
            _reloadExpenses();
          },
        ),
        ChoiceChip(
          label: const Text('Kas Kasir'),
          visualDensity: VisualDensity.compact,
          selected: _opexSource == FundingSource.kasKasir,
          onSelected: (_) {
            setState(() => _opexSource = FundingSource.kasKasir);
            _reloadExpenses();
          },
        ),
        ChoiceChip(
          label: const Text('Kas Owner'),
          visualDensity: VisualDensity.compact,
          selected: _opexSource == FundingSource.kasOwner,
          onSelected: (_) {
            setState(() => _opexSource = FundingSource.kasOwner);
            _reloadExpenses();
          },
        ),
        FilterChip(
          label: const Text('Semua Waktu'),
          visualDensity: VisualDensity.compact,
          selected: _opexAllTime,
          onSelected: (v) {
            setState(() => _opexAllTime = v);
            _reloadExpenses();
          },
        ),
      ],
    );

    return Card(
      child: Padding(
        padding: EdgeInsets.all(compact ? 12 : 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 6,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Riwayat Biaya OPEX',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      '${_expenses.length} catatan • Total ${formatRp(total)} • '
                      'Kas Kasir ${formatRp(kasirTotal)} • Kas Owner ${formatRp(ownerTotal)}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (compact) ...[
              searchField,
              const SizedBox(height: 8),
              chips,
            ] else
              Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(width: 240, child: searchField),
                  chips,
                ],
              ),
            const SizedBox(height: 10),
            if (visible.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(
                  child: Text(
                    'Belum ada riwayat biaya OPEX untuk periode/filter ini.',
                    style: TextStyle(color: Colors.grey),
                  ),
                ),
              )
            else ...[
              const Divider(height: 1),
              for (var i = 0; i < visible.length; i++) ...[
                if (i > 0) const Divider(height: 1),
                Builder(
                  builder: (_) {
                    final e = visible[i];
                    final isKasir = e.fundingSource == FundingSource.kasKasir;
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      e.category,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: isKasir
                                            ? Colors.orange.shade100
                                            : Colors.blueGrey.shade100,
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        isKasir ? 'Kas Kasir' : 'Kas Owner',
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.bold,
                                          color: isKasir
                                              ? Colors.orange.shade900
                                              : Colors.blueGrey.shade900,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  e.note.isEmpty
                                      ? formatDateTime(e.createdAt)
                                      : '${formatDateTime(e.createdAt)} • ${e.note}',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            formatRp(e.amount),
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ],
              if (_expenses.length > previewLimit)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () =>
                        setState(() => _opexExpanded = !_opexExpanded),
                    child: Text(
                      _opexExpanded
                          ? 'Tampilkan ringkas'
                          : 'Lihat semua (${_expenses.length})',
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTrendCard({bool compact = false}) {
    final showYesterdayOverlay = _range == RecapRange.day;
    final hasYesterday =
        showYesterdayOverlay && _yesterdayTrendValues.any((v) => v != 0);

    return Card(
      child: Padding(
        padding: EdgeInsets.all(compact ? 12 : 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 4,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Grafik Tren Penjualan',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (hasYesterday)
                      Text(
                        'Kemarin: ${formatRp(_yesterdayTotalRevenue)}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                  ],
                ),
                Wrap(
                  spacing: 10,
                  children: [
                    _legendDot(Colors.deepOrange, 'Omzet'),
                    _legendDot(Colors.teal, 'Profit'),
                    if (showYesterdayOverlay)
                      _legendDot(Colors.blueGrey, 'Kemarin', dashed: true),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 10),
            TrendLineChart(
              height: compact ? 145 : 160,
              labels: [for (final p in _trendPoints) p.label],
              series: [
                if (hasYesterday)
                  ChartSeries(
                    values: _yesterdayTrendValues,
                    color: Colors.blueGrey,
                    strokeWidth: 1.8,
                    dashed: true,
                  ),
                ChartSeries(
                  values: [for (final p in _trendPoints) p.revenue],
                  color: Colors.deepOrange,
                  strokeWidth: 2.2,
                  fillArea: true,
                ),
                ChartSeries(
                  values: [for (final p in _trendPoints) p.profit],
                  color: Colors.teal,
                  strokeWidth: 1.8,
                ),
              ],
              emptyText: 'Belum ada penjualan pada periode ini.',
            ),
          ],
        ),
      ),
    );
  }

  Widget _legendDot(Color color, String label, {bool dashed = false}) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: dashed ? 14 : 10,
          height: dashed ? 3 : 10,
          decoration: BoxDecoration(
            color: color,
            shape: dashed ? BoxShape.rectangle : BoxShape.circle,
            borderRadius: dashed ? BorderRadius.circular(2) : null,
          ),
        ),
        const SizedBox(width: 5),
        Text(label, style: const TextStyle(fontSize: 12)),
      ],
    );
  }

  Widget _kpiCard(
    String title,
    String value,
    String subtitle,
    Color accent, {
    required double width,
    bool compact = false,
  }) {
    return SizedBox(
      width: width,
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: EdgeInsets.all(compact ? 11 : 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: compact ? 11 : 12,
                  fontWeight: FontWeight.w600,
                  color: accent,
                ),
              ),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  value,
                  style: TextStyle(
                    fontSize: compact ? 17 : 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: compact ? 10.5 : 11,
                  color: Colors.black54,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildItemRanking(List<MenuItemRecap> items) {
    if (items.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 20),
        child: Center(
          child: Text(
            'Belum ada penjualan lunas pada periode ini.',
            style: TextStyle(color: Colors.grey),
          ),
        ),
      );
    }

    int valueOf(MenuItemRecap r) => switch (_metric) {
          _ItemMetric.qty => r.qtySold,
          _ItemMetric.revenue => r.grossRevenue,
          _ItemMetric.profit => r.grossProfit,
        };

    final sorted = [...items]..sort((a, b) => valueOf(b).compareTo(valueOf(a)));
    final total = sorted.fold(0, (s, r) => s + valueOf(r).clamp(0, 1 << 60));
    final maxVal = sorted
        .map((r) => valueOf(r))
        .fold(1, (m, v) => v > m ? v : m);

    return Column(
      children: [
        for (var i = 0; i < sorted.length; i++) ...[
          Builder(
            builder: (ctx) {
              final r = sorted[i];
              final val = valueOf(r);
              final ratio = (val <= 0 ? 0.0 : val / maxVal).clamp(0.0, 1.0);
              final share = total > 0 ? (val / total * 100) : 0.0;
              final valText = _metric == _ItemMetric.qty
                  ? '${r.qtySold} porsi'
                  : formatRp(val);

              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        SizedBox(
                          width: 28,
                          child: Text(
                            '#${i + 1}',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            r.menuName,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        Text(
                          '$valText (${share.toStringAsFixed(0)}%)',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: Container(
                        height: 10,
                        color: Colors.grey.shade200,
                        alignment: Alignment.centerLeft,
                        child: FractionallySizedBox(
                          widthFactor: ratio,
                          child: Container(
                            color: _metric == _ItemMetric.profit
                                ? Colors.teal
                                : Theme.of(ctx).colorScheme.primary,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ],
    );
  }
}
