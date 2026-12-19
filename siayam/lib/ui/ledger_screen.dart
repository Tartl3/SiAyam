import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../core/format.dart';
import '../data/app_db.dart';
import '../data/excel_sync.dart';
import '../data/models.dart';

enum _LedgerPeriod { all, day, week, month, year }

class LedgerScreen extends StatefulWidget {
  const LedgerScreen({
    super.key,
    required this.db,
    required this.refreshTick,
  });

  final AppDb db;
  final int refreshTick;

  @override
  State<LedgerScreen> createState() => _LedgerScreenState();
}

class _LedgerScreenState extends State<LedgerScreen> {
  _LedgerPeriod _period = _LedgerPeriod.all;
  String? _sourceFilter; // null = all, '__local__' = local, else sourceName
  LedgerEntryType? _typeFilter;
  bool _loading = true;
  bool _busy = false;

  CombinedLedgerData? _data;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant LedgerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshTick != widget.refreshTick ||
        oldWidget.db != widget.db) {
      _load();
    }
  }

  (int?, int?) _periodBounds() {
    if (_period == _LedgerPeriod.all) return (null, null);
    final now = DateTime.now();
    final end = DateTime(now.year, now.month, now.day, 23, 59, 59, 999)
        .millisecondsSinceEpoch;
    final todayStart = DateTime(now.year, now.month, now.day);
    final start = switch (_period) {
      _LedgerPeriod.day => todayStart.millisecondsSinceEpoch,
      _LedgerPeriod.week =>
        todayStart.subtract(Duration(days: now.weekday - 1)).millisecondsSinceEpoch,
      _LedgerPeriod.month =>
        DateTime(now.year, now.month, 1).millisecondsSinceEpoch,
      _LedgerPeriod.year => DateTime(now.year, 1, 1).millisecondsSinceEpoch,
      _LedgerPeriod.all => 0,
    };
    return (start, end);
  }

  Future<void> _load() async {
    final (startMs, endMs) = _periodBounds();
    final data = await widget.db.loadCombinedLedger(
      startMs: startMs,
      endMs: endMs,
    );
    if (!mounted) return;
    setState(() {
      _data = data;
      // Clear stale source filter if that imported device was deleted.
      if (_sourceFilter != null &&
          _sourceFilter != '__local__' &&
          !data.importedSummaries.any((s) => s.sourceName == _sourceFilter)) {
        _sourceFilter = null;
      }
      _loading = false;
    });
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _exportExcel() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final (startMs, endMs) = _periodBounds();
      final storeName = (await widget.db.getSetting('store_name')) ?? 'SiAyam';
      final targetPath = p.join(
        Directory.systemTemp.path,
        buildExcelFileName(storeName),
      );
      final file = await exportLedgerToExcel(
        db: widget.db,
        targetPath: targetPath,
        startMs: startMs,
        endMs: endMs,
      );
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          text: 'Ledger Excel $storeName',
        ),
      );
      _toast('Excel siap dibagikan: ${p.basename(file.path)}');
    } catch (e) {
      _toast('Gagal export Excel: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importExcel() async {
    if (_busy) return;
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['xlsx'],
    );
    final path = picked?.files.single.path;
    if (path == null || !mounted) return;

    late final ParsedExcelLedger parsed;
    try {
      parsed = parseLedgerFromExcel(path);
    } catch (e) {
      _toast('Gagal membaca Excel: $e');
      return;
    }

    final nameCtrl = TextEditingController(text: parsed.defaultSourceName);
    final summary = LedgerSummary.fromEntries(
      sourceName: parsed.defaultSourceName,
      isLocal: false,
      entries: parsed.entries,
    );

    final confirmedName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Import Ledger Excel'),
        content: SizedBox(
          width: 380,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Ditemukan ${parsed.entries.length} baris ledger '
                  '(${summary.saleCount} penjualan, Omzet ${formatRp(summary.netRevenue)}).',
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: nameCtrl,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'Nama Perangkat / Cabang Sumber',
                    hintText: 'Misal: Cabang B / HP Kasir 2',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Jika nama sumber sudah ada, data impor sebelumnya untuk sumber tersebut akan diganti.',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () {
              final name = nameCtrl.text.trim();
              if (name.isEmpty) return;
              Navigator.pop(ctx, name);
            },
            child: const Text('Import'),
          ),
        ],
      ),
    );
    if (confirmedName == null || confirmedName.isEmpty) return;

    setState(() => _busy = true);
    try {
      final count = await widget.db.replaceImportedSource(
        sourceName: confirmedName,
        entries: parsed.entries,
      );
      await _load();
      _toast('Berhasil import $count baris dari "$confirmedName"');
    } catch (e) {
      _toast('Import gagal: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmDeleteSource(String sourceName) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus Data Impor?'),
        content: Text(
          'Hapus semua baris ledger yang diimpor dari "$sourceName"? Data perangkat ini tidak terpengaruh.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await widget.db.deleteImportedSource(sourceName);
    await _load();
    _toast('Data impor "$sourceName" dihapus');
  }

  @override
  Widget build(BuildContext context) {
    if (_loading || _data == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final data = _data!;
    final compact = MediaQuery.sizeOf(context).width < 600;
    final pagePad = compact ? 12.0 : 16.0;

    final filteredEntries = data.entries.where((e) {
      if (_sourceFilter == '__local__' && !e.isLocal) return false;
      if (_sourceFilter != null &&
          _sourceFilter != '__local__' &&
          (e.isLocal || e.sourceName != _sourceFilter)) {
        return false;
      }
      if (_typeFilter != null && e.entryType != _typeFilter) return false;
      return true;
    }).toList();

    // ponytail: cap rendered ledger rows at 300 while summaries always sum 100% of rows;
    // ceiling: very large multi-month ledgers truncate list view at 300 rows; add paging if needed.
    const maxRows = 300;
    final visibleEntries = filteredEntries.length > maxRows
        ? filteredEntries.sublist(0, maxRows)
        : filteredEntries;

    Widget segLabel(String text) => compact
        ? FittedBox(fit: BoxFit.scaleDown, child: Text(text, maxLines: 1))
        : Text(text);

    return ListView(
      padding: EdgeInsets.all(pagePad),
      children: [
        // Top Period Switcher + Export / Import Excel
        Wrap(
          spacing: 10,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: compact ? double.infinity : null,
              child: SegmentedButton<_LedgerPeriod>(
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
                    value: _LedgerPeriod.all,
                    label: segLabel('Semua'),
                  ),
                  ButtonSegment(
                    value: _LedgerPeriod.day,
                    label: segLabel(compact ? 'Hari' : 'Hari Ini'),
                  ),
                  ButtonSegment(
                    value: _LedgerPeriod.week,
                    label: segLabel(compact ? 'Minggu' : 'Minggu Ini'),
                  ),
                  ButtonSegment(
                    value: _LedgerPeriod.month,
                    label: segLabel(compact ? 'Bulan' : 'Bulan Ini'),
                  ),
                  ButtonSegment(
                    value: _LedgerPeriod.year,
                    label: segLabel('Tahun'),
                  ),
                ],
                selected: {_period},
                onSelectionChanged: (s) {
                  setState(() => _period = s.first);
                  _load();
                },
              ),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: _busy ? null : _exportExcel,
                  icon: const Icon(Icons.upload_file, size: 18),
                  label: const Text('Export Excel'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _importExcel,
                  icon: const Icon(Icons.download, size: 18),
                  label: const Text('Import Excel'),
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

        // 1) Total Combined Sum Card (Local + All Imported Devices)
        _buildTotalSumCard(data, compact: compact),
        SizedBox(height: compact ? 12 : 16),

        // 2) Breakdown per Device (Local vs Imported)
        const Text(
          'Data Per Perangkat',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        _buildSourceCard(data.localSummary, compact: compact),
        for (final imp in data.importedSummaries) ...[
          const SizedBox(height: 8),
          _buildSourceCard(
            imp,
            compact: compact,
            onDelete: () => _confirmDeleteSource(imp.sourceName),
          ),
        ],
        if (data.importedSummaries.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Belum ada data perangkat impor. Ketuk "Import Excel" untuk menggabungkan data dari perangkat lain.',
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: Colors.grey.shade700),
            ),
          ),
        SizedBox(height: compact ? 14 : 18),

        // 3) Unified Combined Ledger List
        Card(
          child: Padding(
            padding: EdgeInsets.all(compact ? 12 : 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Buku Besar Gabungan',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    Text(
                      '${filteredEntries.length} baris',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                // Source filter chips
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _filterChip(
                        'Semua Perangkat',
                        _sourceFilter == null,
                        () => setState(() => _sourceFilter = null),
                      ),
                      _filterChip(
                        'Lokal (${data.localSummary.sourceName})',
                        _sourceFilter == '__local__',
                        () => setState(() => _sourceFilter = '__local__'),
                      ),
                      for (final imp in data.importedSummaries)
                        _filterChip(
                          imp.sourceName,
                          _sourceFilter == imp.sourceName,
                          () => setState(() => _sourceFilter = imp.sourceName),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                // Type filter chips
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _filterChip(
                        'Semua Jenis',
                        _typeFilter == null,
                        () => setState(() => _typeFilter = null),
                      ),
                      _filterChip(
                        'Penjualan',
                        _typeFilter == LedgerEntryType.sale,
                        () => setState(() => _typeFilter = LedgerEntryType.sale),
                      ),
                      _filterChip(
                        'Belanja',
                        _typeFilter == LedgerEntryType.purchase,
                        () => setState(
                            () => _typeFilter = LedgerEntryType.purchase),
                      ),
                      _filterChip(
                        'OPEX',
                        _typeFilter == LedgerEntryType.opex,
                        () => setState(() => _typeFilter = LedgerEntryType.opex),
                      ),
                      _filterChip(
                        'Waste',
                        _typeFilter == LedgerEntryType.waste,
                        () =>
                            setState(() => _typeFilter = LedgerEntryType.waste),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 16),
                if (visibleEntries.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 20),
                    child: Center(
                      child: Text(
                        'Belum ada data ledger untuk filter ini.',
                        style: TextStyle(color: Colors.grey),
                      ),
                    ),
                  )
                else ...[
                  for (var i = 0; i < visibleEntries.length; i++) ...[
                    if (i > 0) const Divider(height: 1),
                    _buildEntryRow(visibleEntries[i]),
                  ],
                  if (filteredEntries.length > maxRows)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(
                        'Menampilkan $maxRows dari ${filteredEntries.length} baris terbaru (total ringkasan menghitung seluruh baris).',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTotalSumCard(CombinedLedgerData data, {required bool compact}) {
    final t = data.totalSummary;
    final deviceLabel = data.importedSummaries.isEmpty
        ? '1 perangkat lokal'
        : '1 lokal + ${data.importedSummaries.length} perangkat impor';

    return Card(
      color: Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.35),
      child: Padding(
        padding: EdgeInsets.all(compact ? 12 : 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Total Gabungan (Semua Ledger)',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
                Chip(
                  label: Text(deviceLabel, style: const TextStyle(fontSize: 11)),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 10),
            LayoutBuilder(
              builder: (_, constraints) {
                const gap = 8.0;
                final twoCol = constraints.maxWidth < 560;
                final tileW = twoCol
                    ? (constraints.maxWidth - gap) / 2
                    : (constraints.maxWidth - gap * 3) / 4;
                return Wrap(
                  spacing: gap,
                  runSpacing: gap,
                  children: [
                    _sumMetricTile(
                      'Omzet Bersih',
                      formatRp(t.netRevenue),
                      '${t.saleCount} trx • Tunai ${formatRp(t.cashRevenue)} • QRIS ${formatRp(t.qrisRevenue)}',
                      Colors.deepOrange,
                      tileW,
                    ),
                    _sumMetricTile(
                      'Gross Profit',
                      formatRp(t.grossProfit),
                      'HPP ${formatRp(t.totalHpp)} • Diskon ${formatRp(t.totalDiscount)}',
                      Colors.teal,
                      tileW,
                    ),
                    _sumMetricTile(
                      'Total Keluar',
                      formatRp(t.totalOutflow),
                      'Belanja ${formatRp(t.purchaseSpend)} • OPEX ${formatRp(t.opexTotal)} • Waste ${formatRp(t.wasteCost)}',
                      Colors.brown,
                      tileW,
                    ),
                    _sumMetricTile(
                      'Net Cash Flow',
                      formatRp(t.netCash),
                      'Omzet − Belanja − OPEX',
                      t.netCash >= 0 ? Colors.green : Colors.red,
                      tileW,
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _sumMetricTile(
    String title,
    String value,
    String subtitle,
    Color accent,
    double width,
  ) {
    return SizedBox(
      width: width,
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: accent,
              ),
            ),
            const SizedBox(height: 3),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const SizedBox(height: 3),
            Text(
              subtitle,
              style: const TextStyle(fontSize: 10.5, color: Colors.black54),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSourceCard(
    LedgerSummary s, {
    required bool compact,
    VoidCallback? onDelete,
  }) {
    final badgeBg = s.isLocal ? Colors.deepOrange.shade100 : Colors.indigo.shade100;
    final badgeFg = s.isLocal ? Colors.deepOrange.shade900 : Colors.indigo.shade900;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: EdgeInsets.all(compact ? 11 : 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: badgeBg,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    s.isLocal ? 'LOKAL' : 'IMPOR',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: badgeFg,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    s.sourceName,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                if (s.importedAt != null)
                  Text(
                    formatDate(s.importedAt!),
                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                  ),
                if (onDelete != null)
                  IconButton(
                    tooltip: 'Hapus sumber impor',
                    visualDensity: VisualDensity.compact,
                    onPressed: onDelete,
                    icon: const Icon(
                      Icons.delete_outline,
                      size: 19,
                      color: Colors.red,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                Text(
                  'Omzet: ${formatRp(s.netRevenue)} (${s.saleCount} trx)',
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 12.5,
                  ),
                ),
                Text(
                  'Profit: ${formatRp(s.grossProfit)}',
                  style: const TextStyle(
                    color: Colors.teal,
                    fontWeight: FontWeight.w600,
                    fontSize: 12.5,
                  ),
                ),
                Text(
                  'Belanja: ${formatRp(s.purchaseSpend)}',
                  style: const TextStyle(fontSize: 12),
                ),
                Text(
                  'OPEX: ${formatRp(s.opexTotal)}',
                  style: const TextStyle(fontSize: 12),
                ),
                Text(
                  'Net Cash: ${formatRp(s.netCash)}',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 12.5,
                    color: s.netCash >= 0 ? Colors.green.shade800 : Colors.red,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _filterChip(String label, bool selected, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: FilterChip(
        visualDensity: VisualDensity.compact,
        label: Text(label, style: const TextStyle(fontSize: 12)),
        selected: selected,
        onSelected: (_) => onTap(),
      ),
    );
  }

  Widget _buildEntryRow(LedgerEntry e) {
    final (typeLabel, typeColor) = switch (e.entryType) {
      LedgerEntryType.sale => ('JUAL', Colors.green),
      LedgerEntryType.purchase => ('BELANJA', Colors.orange),
      LedgerEntryType.opex => ('OPEX', Colors.brown),
      LedgerEntryType.waste => ('WASTE', Colors.red),
    };
    final amt = e.signedAmount;
    final amtText = amt >= 0 ? '+${formatRp(amt)}' : formatRp(amt);
    final metaParts = <String>[
      formatDateTime(e.createdAt),
      if (e.paymentMethod != null)
        e.paymentMethod == PaymentMethod.cash ? 'Tunai' : 'QRIS',
      if (e.fundingSource != null)
        e.fundingSource == FundingSource.kasKasir ? 'Kas Kasir' : 'Kas Owner',
      if (e.subtitle.isNotEmpty) e.subtitle,
    ];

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
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 5, vertical: 1),
                      decoration: BoxDecoration(
                        color: typeColor.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        typeLabel,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: typeColor.shade800,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 5, vertical: 1),
                      decoration: BoxDecoration(
                        color: e.isLocal
                            ? Colors.deepOrange.shade50
                            : Colors.indigo.shade50,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        e.isLocal ? 'Lokal' : e.sourceName,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: e.isLocal
                              ? Colors.deepOrange.shade900
                              : Colors.indigo.shade900,
                        ),
                      ),
                    ),
                    Text(
                      e.title,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13.5,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  metaParts.join(' • '),
                  style: const TextStyle(fontSize: 11.5, color: Colors.black54),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            amtText,
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 13.5,
              color: amt >= 0 ? Colors.green.shade800 : Colors.red.shade800,
            ),
          ),
        ],
      ),
    );
  }
}
