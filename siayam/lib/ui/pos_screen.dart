import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/format.dart';
import '../core/receipt_text.dart';
import '../data/app_db.dart';
import '../data/models.dart';

enum _PosSubView { cashier, openBills, history }

enum _HistoryPeriod { today, week, month, all }

class _CartLine {
  _CartLine({required this.menu, required this.qty, required this.orderMode});

  final MenuItem menu;
  int qty;
  OrderMode orderMode;
  String note = '';
}

class PosScreen extends StatefulWidget {
  const PosScreen({
    super.key,
    required this.db,
    this.appMode = AppMode.kitchenCenter,
    required this.refreshTick,
    required this.onDataChanged,
  });

  final AppDb db;
  final AppMode appMode;
  final int refreshTick;
  final VoidCallback onDataChanged;

  @override
  State<PosScreen> createState() => _PosScreenState();
}

class _PosScreenState extends State<PosScreen> {
  _PosSubView _subView = _PosSubView.cashier;
  bool _loading = true;

  List<MenuItem> _menus = const [];
  List<OrderRecord> _openOrders = const [];
  Map<int, List<OrderItemRecord>> _openItemsMap = const {};

  // Cashier state
  String _selectedCategory = 'Semua';
  OrderMode _defaultMode = OrderMode.dineIn;
  bool _showMobileCart = false;
  final List<_CartLine> _cart = [];
  final _tableCtrl = TextEditingController();
  final _discountCtrl = TextEditingController();

  // History filter state
  final _searchCtrl = TextEditingController();
  OrderStatus? _historyStatus;
  PaymentMethod? _historyPayment;
  _HistoryPeriod _historyPeriod = _HistoryPeriod.today;
  List<OrderRecord> _historyOrders = const [];

  @override
  void initState() {
    super.initState();
    _reloadAll();
  }

  @override
  void didUpdateWidget(covariant PosScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshTick != widget.refreshTick ||
        oldWidget.db != widget.db) {
      _reloadAll();
    }
  }

  @override
  void dispose() {
    _tableCtrl.dispose();
    _discountCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _reloadAll() async {
    final menus = await widget.db.listMenuItems();
    final openOrders = await widget.db.listOrders(status: OrderStatus.open);
    final openItemsMap = <int, List<OrderItemRecord>>{};
    for (final o in openOrders) {
      openItemsMap[o.id] = await widget.db.getOrderItems(o.id);
    }
    final history = await _queryHistory();

    if (!mounted) return;
    setState(() {
      _menus = menus;
      _openOrders = openOrders;
      _openItemsMap = openItemsMap;
      _historyOrders = history;
      _loading = false;
    });
  }

  Future<List<OrderRecord>> _queryHistory() {
    final now = DateTime.now();
    int? startMs;
    int? endMs;
    if (_historyPeriod != _HistoryPeriod.all) {
      final todayStart = DateTime(now.year, now.month, now.day);
      final end = DateTime(now.year, now.month, now.day, 23, 59, 59, 999);
      endMs = end.millisecondsSinceEpoch;
      startMs = switch (_historyPeriod) {
        _HistoryPeriod.today => todayStart.millisecondsSinceEpoch,
        _HistoryPeriod.week =>
          todayStart.subtract(const Duration(days: 6)).millisecondsSinceEpoch,
        _HistoryPeriod.month => DateTime(
          now.year,
          now.month,
          1,
        ).millisecondsSinceEpoch,
        _HistoryPeriod.all => null,
      };
    }
    return widget.db.listOrders(
      status: _historyStatus,
      paymentMethod: _historyPayment,
      search: _searchCtrl.text,
      startMs: startMs,
      endMs: endMs,
    );
  }

  Future<void> _reloadHistory() async {
    final history = await _queryHistory();
    if (mounted) setState(() => _historyOrders = history);
  }

  int get _cartSubtotal =>
      _cart.fold(0, (sum, l) => sum + l.menu.price * l.qty);

  int get _rawDiscountPct => int.tryParse(_discountCtrl.text.trim()) ?? 0;

  int get _discountPct => _rawDiscountPct.clamp(0, 100);

  int get _discountValue => (_cartSubtotal * _discountPct / 100).round();

  int get _cartTotal =>
      (_cartSubtotal - _discountValue).clamp(0, _cartSubtotal);

  void _addToCart(MenuItem menu) {
    setState(() {
      final idx = _cart.indexWhere(
        (l) =>
            l.menu.id == menu.id &&
            l.orderMode == _defaultMode &&
            l.note.isEmpty,
      );
      if (idx >= 0) {
        _cart[idx].qty += 1;
      } else {
        _cart.add(_CartLine(menu: menu, qty: 1, orderMode: _defaultMode));
      }
    });
  }

  Future<void> _editCartNote(_CartLine line) async {
    final ctrl = TextEditingController(text: line.note);
    final saved = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Catatan — ${line.menu.name}'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'Contoh: pisah sambal, paha, tidak pedas',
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
    if (saved != null) setState(() => line.note = saved);
  }

  Future<({PaymentMethod method, int discount, int cashReceived})?>
  _showPaymentPopup({
    required String title,
    required int subtotal,
    int initialDiscountPct = 0,
    bool allowDiscountEdit = false,
    String? subtitle,
  }) async {
    PaymentMethod? pickedMethod;
    final discCtrl = TextEditingController(
      text: initialDiscountPct > 0 ? '$initialDiscountPct' : '',
    );
    final cashCtrl = TextEditingController();

    return showDialog<
      ({PaymentMethod method, int discount, int cashReceived})
    >(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) {
          int readRawPct() => allowDiscountEdit
              ? (int.tryParse(discCtrl.text.trim()) ?? 0)
              : initialDiscountPct;
          int readDiscPct() => readRawPct().clamp(0, 100);
          int readDisc() => (subtotal * readDiscPct() / 100).round();
          int readTotal() => (subtotal - readDisc()).clamp(0, subtotal);

          return AlertDialog(
            title: Text(title),
            content: SizedBox(
              width: 360,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (subtitle != null && subtitle.isNotEmpty) ...[
                      Text(
                        subtitle,
                        style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                          color: Colors.grey.shade700,
                        ),
                      ),
                      const SizedBox(height: 6),
                    ],
                    ListenableBuilder(
                      listenable: discCtrl,
                      builder: (_, _) {
                        final discRp = readDisc();
                        final pct = readDiscPct();
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Total: ${formatRp(readTotal())}',
                              style: Theme.of(ctx).textTheme.headlineSmall
                                  ?.copyWith(fontWeight: FontWeight.bold),
                            ),
                            if (discRp > 0)
                              Text(
                                'Diskon $pct%: -${formatRp(discRp)}',
                                style: Theme.of(ctx).textTheme.bodySmall,
                              ),
                          ],
                        );
                      },
                    ),
                    if (allowDiscountEdit && pickedMethod == null) ...[
                      const SizedBox(height: 12),
                      TextField(
                        controller: discCtrl,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                          LengthLimitingTextInputFormatter(3),
                        ],
                        decoration: const InputDecoration(
                          labelText: 'Diskon (%)',
                          suffixText: '%',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    if (pickedMethod == null) ...[
                      Text(
                        'Pilih metode pembayaran:',
                        style: Theme.of(ctx).textTheme.labelMedium,
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.tonal(
                              style: FilledButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 16,
                                ),
                              ),
                              onPressed: () {
                                if (readRawPct() > 100) return;
                                setDlg(() => pickedMethod = PaymentMethod.cash);
                              },
                              child: const Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.payments_outlined, size: 28),
                                  SizedBox(height: 6),
                                  Text(
                                    'Tunai',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: FilledButton(
                              style: FilledButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 16,
                                ),
                              ),
                              onPressed: () {
                                if (readRawPct() > 100) return;
                                Navigator.pop(ctx, (
                                  method: PaymentMethod.qris,
                                  discount: readDisc(),
                                  cashReceived: 0,
                                ));
                              },
                              child: const Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.qr_code_2, size: 28),
                                  SizedBox(height: 6),
                                  Text(
                                    'QRIS',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ] else ...[
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          ActionChip(
                            label: const Text('Pas'),
                            onPressed: () => cashCtrl.text = '${readTotal()}',
                          ),
                          for (final nom in const [20000, 50000, 100000])
                            ActionChip(
                              label: Text('${nom ~/ 1000}k'),
                              onPressed: () => cashCtrl.text = '$nom',
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: cashCtrl,
                        autofocus: true,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        decoration: const InputDecoration(
                          labelText: 'Uang Diterima (kosong = Pas)',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 6),
                      ListenableBuilder(
                        listenable: Listenable.merge([discCtrl, cashCtrl]),
                        builder: (_, _) {
                          final total = readTotal();
                          final cash = int.tryParse(cashCtrl.text.trim()) ?? 0;
                          if (cash > 0 && cash < total) {
                            return Text(
                              'Kurang ${formatRp(total - cash)}',
                              style: Theme.of(ctx).textTheme.bodySmall
                                  ?.copyWith(color: Colors.red),
                            );
                          }
                          final change = cash > total ? cash - total : 0;
                          return Text(
                            'Kembalian: ${formatRp(change)}',
                            style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          );
                        },
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              if (pickedMethod != null)
                TextButton(
                  onPressed: () => setDlg(() => pickedMethod = null),
                  child: const Text('Kembali'),
                ),
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Batal'),
              ),
              if (pickedMethod == PaymentMethod.cash)
                FilledButton(
                  onPressed: () {
                    final total = readTotal();
                    final cash = int.tryParse(cashCtrl.text.trim()) ?? 0;
                    final paidCash = cash == 0 ? total : cash;
                    if (paidCash < total) return;
                    Navigator.pop(ctx, (
                      method: PaymentMethod.cash,
                      discount: readDisc(),
                      cashReceived: paidCash,
                    ));
                  },
                  child: const Text('Konfirmasi Bayar'),
                ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _submitOrder({required bool isOpenBill}) async {
    if (_cart.isEmpty) return;
    if (_rawDiscountPct > 100) {
      _toast('Diskon maksimal 100%');
      return;
    }

    var tableTag = _tableCtrl.text.trim();
    if (isOpenBill && tableTag.isEmpty) {
      final prompted = await _promptText(
        title: 'Nama Meja / Tamu (Open Bill)',
        hint: 'Contoh: Meja 4 - Bang Reza',
      );
      if (prompted == null || prompted.isEmpty) return;
      tableTag = prompted;
    }

    PaymentMethod? method;
    var discount = _discountValue;
    var cashReceived = 0;
    if (!isOpenBill) {
      final payment = await _showPaymentPopup(
        title: 'Pilih Pembayaran',
        subtotal: _cartSubtotal,
        initialDiscountPct: _discountPct,
      );
      if (payment == null) return;
      method = payment.method;
      discount = payment.discount;
      cashReceived = payment.cashReceived;
    }

    try {
      final order = await widget.db.createOrder(
        defaultMode: _defaultMode,
        tableTag: tableTag,
        discount: discount,
        paymentMethod: isOpenBill ? null : method,
        cashReceived: cashReceived,
        isOpenBill: isOpenBill,
        lines: _cart
            .map(
              (l) => CartLineInput(
                menuItemId: l.menu.id!,
                qty: l.qty,
                orderMode: l.orderMode,
                note: l.note,
              ),
            )
            .toList(),
      );

      setState(() {
        _cart.clear();
        _tableCtrl.clear();
        _discountCtrl.clear();
        _showMobileCart = false;
      });
      await _reloadAll();
      widget.onDataChanged();

      if (!mounted) return;
      if (isOpenBill) {
        _toast('Open Bill ${order.orderNo} (${order.tableTag}) tersimpan');
      } else {
        final kembalian = order.paymentMethod == PaymentMethod.cash
            ? ' • Kembali ${formatRp(order.cashChange)}'
            : ' • QRIS';
        _toast(
          'Lunas ${order.orderNo} (${formatRp(order.totalRevenue)})$kembalian',
        );
      }
    } catch (e) {
      _toast('Gagal simpan pesanan: $e');
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<String?> _promptText({
    required String title,
    required String hint,
  }) async {
    final ctrl = TextEditingController();
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(
            hintText: hint,
            border: const OutlineInputBorder(),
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
    return res;
  }

  // ── Open Bill Actions ──────────────────────────────────────────────────────

  Future<void> _addItemToOpenOrder(OrderRecord order) async {
    if (_menus.isEmpty) return;
    MenuItem selected = _menus.first;
    var qty = 1;
    var mode = order.defaultMode;
    final noteCtrl = TextEditingController();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text('+ Item ke ${order.orderNo} (${order.tableTag})'),
          content: SizedBox(
            width: 380,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<MenuItem>(
                    initialValue: selected,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Pilih Menu',
                      border: OutlineInputBorder(),
                    ),
                    items: _menus
                        .map(
                          (m) => DropdownMenuItem(
                            value: m,
                            child: Text('${m.name} (${formatRp(m.price)})'),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setDlg(() => selected = v);
                    },
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      SegmentedButton<OrderMode>(
                        segments: const [
                          ButtonSegment(
                            value: OrderMode.dineIn,
                            label: Text('Dine-In'),
                          ),
                          ButtonSegment(
                            value: OrderMode.takeaway,
                            label: Text('Takeaway'),
                          ),
                        ],
                        selected: {mode},
                        onSelectionChanged: (s) => setDlg(() => mode = s.first),
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            onPressed: qty > 1
                                ? () => setDlg(() => qty--)
                                : null,
                            icon: const Icon(Icons.remove_circle_outline),
                          ),
                          Text(
                            '$qty',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          IconButton(
                            onPressed: () => setDlg(() => qty++),
                            icon: const Icon(Icons.add_circle_outline),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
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
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Tambah'),
            ),
          ],
        ),
      ),
    );

    final note = noteCtrl.text.trim();
    if (confirmed != true) return;

    await widget.db.addItemsToOpenOrder(
      orderId: order.id,
      lines: [
        CartLineInput(
          menuItemId: selected.id!,
          qty: qty,
          orderMode: mode,
          note: note,
        ),
      ],
    );
    await _reloadAll();
    widget.onDataChanged();
    _toast('Ditambahkan ${qty}x ${selected.name} ke ${order.orderNo}');
  }

  Future<void> _cancelOpenItem(OrderRecord order, OrderItemRecord item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Batalkan Item?'),
        content: Text(
          'Hapus ${item.qty}x ${item.menuName} dari ${order.orderNo} dan kembalikan stoknya?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Tidak'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Ya, Batalkan'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await widget.db.cancelOpenOrderItem(
      orderId: order.id,
      orderItemId: item.id,
    );
    await _reloadAll();
    widget.onDataChanged();
    _toast('Item ${item.menuName} dibatalkan (+stok kembali)');
  }

  Future<void> _settleOpenBill(OrderRecord order) async {
    final items = _openItemsMap[order.id] ?? const [];
    final subtotal = items
        .where((i) => !i.isCanceled)
        .fold(0, (s, i) => s + i.lineSubtotal);
    if (subtotal == 0 && items.every((i) => i.isCanceled)) {
      _toast('Semua item sudah batal; silakan Void pesanan ini');
      return;
    }

    final initialPct = order.discount > 0 && subtotal > 0
        ? ((order.discount * 100) / subtotal).round().clamp(0, 100)
        : 0;
    final payment = await _showPaymentPopup(
      title: 'Bayar ${order.orderNo} — ${order.tableTag}',
      subtitle: 'Dibuka: ${formatDateTime(order.createdAt)}',
      subtotal: subtotal,
      initialDiscountPct: initialPct,
      allowDiscountEdit: true,
    );
    if (payment == null) return;

    final paid = await widget.db.settleOpenOrder(
      orderId: order.id,
      paymentMethod: payment.method,
      discount: payment.discount,
      cashReceived: payment.cashReceived,
    );
    await _reloadAll();
    widget.onDataChanged();
    final kembalian = paid.paymentMethod == PaymentMethod.cash
        ? ' • Kembali ${formatRp(paid.cashChange)}'
        : ' • QRIS';
    _toast('Lunas ${paid.orderNo} (${formatRp(paid.totalRevenue)})$kembalian');
  }

  Future<void> _voidOrderFlow(OrderRecord order) async {
    final reason = await _promptText(
      title: 'Void / Refund ${order.orderNo} (+Stok)',
      hint: 'Alasan void (misal: salah input / batal)',
    );
    if (reason == null) return;
    await widget.db.voidOrder(orderId: order.id, reason: reason);
    await _reloadAll();
    widget.onDataChanged();
    _toast('${order.orderNo} di-VOID & stok dikembalikan');
  }

  Future<void> _showOrderDetail(OrderRecord order) async {
    final items = await widget.db.getOrderItems(order.id);
    final storeName = (await widget.db.getSetting('store_name')) ?? 'SiAyam';
    if (!mounted) return;

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Text(order.orderNo),
            const SizedBox(width: 8),
            _statusBadge(order.status),
          ],
        ),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Waktu: ${formatDateTime(order.paidAt ?? order.createdAt)}',
                ),
                if (order.tableTag.isNotEmpty)
                  Text('Meja / Tamu: ${order.tableTag}'),
                if (order.paymentMethod != null)
                  Text(
                    'Pembayaran: ${order.paymentMethod == PaymentMethod.cash ? 'Tunai' : 'QRIS'}',
                  ),
                const Divider(),
                for (final item in items)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${item.qty}x ${item.menuName} '
                                '(${item.orderMode == OrderMode.takeaway ? 'TA' : 'DI'})',
                                style: TextStyle(
                                  decoration: item.isCanceled
                                      ? TextDecoration.lineThrough
                                      : null,
                                  color: item.isCanceled ? Colors.grey : null,
                                ),
                              ),
                              if (item.note.isNotEmpty)
                                Text(
                                  'Catatan: ${item.note}',
                                  style: Theme.of(ctx).textTheme.bodySmall,
                                ),
                              if (!item.isCanceled)
                                Text(
                                  'HPP: ${formatRp(item.lineHpp)}',
                                  style: Theme.of(ctx).textTheme.bodySmall
                                      ?.copyWith(color: Colors.teal),
                                ),
                            ],
                          ),
                        ),
                        Text(
                          formatRp(item.lineSubtotal),
                          style: TextStyle(
                            decoration: item.isCanceled
                                ? TextDecoration.lineThrough
                                : null,
                            color: item.isCanceled ? Colors.grey : null,
                          ),
                        ),
                      ],
                    ),
                  ),
                const Divider(),
                if (order.discount > 0)
                  _kvRow('Diskon', '-${formatRp(order.discount)}'),
                _kvRow('Total', formatRp(order.totalRevenue), bold: true),
                if (order.paymentMethod == PaymentMethod.cash &&
                    order.status == OrderStatus.paid) ...[
                  _kvRow('Diterima', formatRp(order.cashReceived)),
                  _kvRow('Kembalian', formatRp(order.cashChange)),
                ],
                const Divider(),
                _kvRow('HPP Terkunci', formatRp(order.totalHpp)),
                _kvRow('Gross Profit', formatRp(order.grossProfit), bold: true),
                if (order.status == OrderStatus.voided) ...[
                  const Divider(),
                  Text(
                    'Alasan Void: ${order.voidReason?.isEmpty ?? true ? '-' : order.voidReason}',
                    style: const TextStyle(color: Colors.red),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () async {
              final text = buildReceiptText(order, items, storeName: storeName);
              await Clipboard.setData(ClipboardData(text: text));
              if (ctx.mounted) Navigator.pop(ctx);
              _toast('Struk ${order.orderNo} disalin');
            },
            icon: const Icon(Icons.copy, size: 18),
            label: const Text('Salin Struk'),
          ),
          if (order.status != OrderStatus.voided)
            TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: Colors.red),
              onPressed: () async {
                Navigator.pop(ctx);
                await _voidOrderFlow(order);
              },
              icon: const Icon(Icons.undo, size: 18),
              label: const Text('Void (+Stok)'),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Tutup'),
          ),
        ],
      ),
    );
  }

  Widget _kvRow(String k, String v, {bool bold = false}) {
    final style = bold
        ? const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)
        : null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(k, style: style),
          Text(v, style: style),
        ],
      ),
    );
  }

  Widget _statusBadge(OrderStatus status) {
    final (label, color) = switch (status) {
      OrderStatus.paid => ('LUNAS', Colors.green),
      OrderStatus.open => ('OPEN BILL', Colors.orange),
      OrderStatus.voided => ('VOID', Colors.red),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color.shade800,
          fontSize: 11,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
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
    final segButton = SegmentedButton<_PosSubView>(
      showSelectedIcon: !compact,
      style: compact
          ? const ButtonStyle(
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              minimumSize: WidgetStatePropertyAll(Size(0, 36)),
              padding: WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: 6),
              ),
            )
          : null,
      segments: [
        ButtonSegment(
          value: _PosSubView.cashier,
          icon: compact ? null : const Icon(Icons.point_of_sale),
          label: segLabel(compact ? 'Kasir' : 'Menu Kasir'),
        ),
        ButtonSegment(
          value: _PosSubView.openBills,
          icon: compact ? null : const Icon(Icons.receipt_long),
          label: segLabel(
            compact
                ? 'Bill (${_openOrders.length})'
                : 'Open Bill (${_openOrders.length})',
          ),
        ),
        ButtonSegment(
          value: _PosSubView.history,
          icon: compact ? null : const Icon(Icons.history),
          label: segLabel('Riwayat'),
        ),
      ],
      selected: {_subView},
      onSelectionChanged: (s) {
        FocusManager.instance.primaryFocus?.unfocus();
        setState(() => _subView = s.first);
        if (s.first == _PosSubView.history) _reloadHistory();
      },
    );
    return Column(
      children: [
        // Top Sub-View Bar
        Padding(
          padding: EdgeInsets.fromLTRB(
            compact ? 12 : 16,
            compact ? 8 : 12,
            compact ? 4 : 16,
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
              const SizedBox(width: 4),
              IconButton(
                visualDensity: compact ? VisualDensity.compact : null,
                tooltip: 'Refresh',
                onPressed: _reloadAll,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: switch (_subView) {
            _PosSubView.cashier => _buildCashierView(),
            _PosSubView.openBills => _buildOpenBillsView(),
            _PosSubView.history => _buildHistoryView(),
          },
        ),
      ],
    );
  }

  Widget _buildCashierView() {
    if (_menus.isEmpty) {
      final isOutlet = widget.appMode == AppMode.outlet;
      return Center(
        child: Card(
          margin: const EdgeInsets.all(24),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.restaurant_menu, size: 48),
                const SizedBox(height: 12),
                const Text(
                  'Belum ada menu POS',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Text(
                  isOutlet
                      ? 'Tambahkan menu di tab Stok untuk mulai berjualan.'
                      : 'Tambahkan bahan baku dan menu di tab Gudang untuk mulai berjualan.',
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      );
    }

    final wide = MediaQuery.sizeOf(context).width >= 760;
    if (wide) {
      return Row(
        children: [
          Expanded(flex: 6, child: RepaintBoundary(child: _buildMenuGrid())),
          const VerticalDivider(width: 1),
          Expanded(flex: 4, child: _buildCartPanel()),
        ],
      );
    }

    if (_showMobileCart) {
      final totalQty = _cart.fold(0, (s, l) => s + l.qty);
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Row(
              children: [
                TextButton.icon(
                  onPressed: () {
                    FocusManager.instance.primaryFocus?.unfocus();
                    setState(() => _showMobileCart = false);
                  },
                  icon: const Icon(Icons.arrow_back, size: 18),
                  label: const Text('Menu'),
                ),
                const Spacer(),
                Flexible(
                  child: Text(
                    'Keranjang ($totalQty item)',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                const SizedBox(width: 8),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(child: _buildCartPanel()),
        ],
      );
    }

    final totalQty = _cart.fold(0, (s, l) => s + l.qty);
    return Column(
      children: [
        Expanded(child: _buildMenuGrid()),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      totalQty == 0
                          ? 'Keranjang kosong'
                          : '$totalQty item di keranjang',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    Text(
                      formatRp(_cartTotal),
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
              FilledButton.icon(
                onPressed: () => setState(() => _showMobileCart = true),
                icon: const Icon(Icons.shopping_cart_checkout, size: 18),
                label: Text(totalQty == 0 ? 'Keranjang' : 'Bayar ($totalQty)'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildMenuGrid() {
    final categories = [
      'Semua',
      ...{for (final m in _menus) m.category},
    ];
    final filtered = _selectedCategory == 'Semua'
        ? _menus
        : _menus.where((m) => m.category == _selectedCategory).toList();

    final compact = MediaQuery.sizeOf(context).width < 600;
    final pad = compact ? 12.0 : 16.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.fromLTRB(pad, compact ? 8 : 12, pad, 6),
          child: Row(
            children: [
              for (final cat in categories)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: FilterChip(
                    visualDensity: compact ? VisualDensity.compact : null,
                    label: Text(cat),
                    selected: _selectedCategory == cat,
                    onSelected: (_) => setState(() => _selectedCategory = cat),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: GridView.builder(
            padding: EdgeInsets.fromLTRB(pad, 4, pad, 12),
            gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 210,
              mainAxisExtent: compact ? 110 : 114,
              crossAxisSpacing: compact ? 8 : 10,
              mainAxisSpacing: compact ? 8 : 10,
            ),
            itemCount: filtered.length,
            itemBuilder: (context, i) {
              final menu = filtered[i];

              return Card(
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => _addToCart(menu),
                  child: Padding(
                    padding: EdgeInsets.all(compact ? 10 : 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          menu.category,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(color: Colors.grey.shade700),
                        ),
                        const SizedBox(height: 4),
                        Expanded(
                          child: Text(
                            menu.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: compact ? 14 : 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Text(
                          formatRp(menu.price),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: compact ? 15 : 16,
                            fontWeight: FontWeight.bold,
                            color: Theme.of(context).colorScheme.primary,
                          ),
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

  Widget _buildCartPanel() {
    return ListView(
      padding: const EdgeInsets.all(12),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        Row(
          children: [
            Expanded(
              child: SegmentedButton<OrderMode>(
                segments: const [
                  ButtonSegment(
                    value: OrderMode.dineIn,
                    label: Text('Dine-In'),
                  ),
                  ButtonSegment(
                    value: OrderMode.takeaway,
                    label: Text('Takeaway'),
                  ),
                ],
                selected: {_defaultMode},
                onSelectionChanged: (s) =>
                    setState(() => _defaultMode = s.first),
              ),
            ),
            if (_cart.isNotEmpty)
              IconButton(
                tooltip: 'Kosongkan keranjang',
                onPressed: () => setState(() => _cart.clear()),
                icon: const Icon(Icons.delete_outline),
              ),
          ],
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _tableCtrl,
          decoration: const InputDecoration(
            isDense: true,
            labelText: 'Meja / Nama Tamu (opsional / untuk Open Bill)',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        if (_cart.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 28),
            child: Center(
              child: Text(
                'Ketuk menu untuk menambahkan pesanan',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.grey),
              ),
            ),
          )
        else
          for (var idx = 0; idx < _cart.length; idx++) ...[
            if (idx > 0) const Divider(height: 1),
            _buildCartLineTile(idx, _cart[idx]),
          ],
        const Divider(),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _discountCtrl,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(3),
                ],
                decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'Diskon (%)',
                  suffixText: '%',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            const SizedBox(width: 12),
            ListenableBuilder(
              listenable: _discountCtrl,
              builder: (_, _) {
                final discRp = _discountValue;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      discRp > 0
                          ? 'DISKON $_discountPct% (-${formatRp(discRp)})'
                          : 'TOTAL',
                      style: const TextStyle(fontSize: 11),
                    ),
                    Text(
                      formatRp(_cartTotal),
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                onPressed: _cart.isEmpty
                    ? null
                    : () => _submitOrder(isOpenBill: true),
                icon: const Icon(Icons.schedule, size: 18),
                label: const Text(
                  'Bayar Nanti',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                onPressed: _cart.isEmpty
                    ? null
                    : () => _submitOrder(isOpenBill: false),
                icon: const Icon(Icons.payments_outlined, size: 18),
                label: const Text(
                  'Bayar',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildCartLineTile(int idx, _CartLine line) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  line.menu.name,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    InkWell(
                      onTap: () => setState(() {
                        line.orderMode = line.orderMode == OrderMode.dineIn
                            ? OrderMode.takeaway
                            : OrderMode.dineIn;
                      }),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: line.orderMode == OrderMode.takeaway
                              ? Colors.amber.shade100
                              : Colors.blue.shade50,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          line.orderMode == OrderMode.takeaway
                              ? 'Takeaway'
                              : 'Dine-In',
                          style: const TextStyle(fontSize: 11),
                        ),
                      ),
                    ),
                    InkWell(
                      onTap: () => _editCartNote(line),
                      child: Text(
                        line.note.isEmpty ? '+ catatan' : line.note,
                        style: TextStyle(
                          fontSize: 11,
                          color: line.note.isEmpty
                              ? Colors.grey
                              : Colors.deepOrange,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          IconButton(
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 32, height: 32),
            onPressed: () => setState(() {
              if (line.qty > 1) {
                line.qty--;
              } else {
                _cart.removeAt(idx);
              }
            }),
            icon: const Icon(Icons.remove_circle_outline, size: 20),
          ),
          Text(
            '${line.qty}',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          IconButton(
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 32, height: 32),
            onPressed: () => setState(() => line.qty++),
            icon: const Icon(Icons.add_circle_outline, size: 20),
          ),
          SizedBox(
            width: 72,
            child: Text(
              formatRp(line.menu.price * line.qty),
              textAlign: TextAlign.right,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOpenBillsView() {
    if (_openOrders.isEmpty) {
      return const Center(
        child: Text(
          'Tidak ada Open Bill aktif saat ini.',
          style: TextStyle(color: Colors.grey),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: _openOrders.length,
      itemBuilder: (ctx, idx) {
        final order = _openOrders[idx];
        final items = (_openItemsMap[order.id] ?? const [])
            .where((i) => !i.isCanceled)
            .toList();

        return Card(
          margin: const EdgeInsets.only(bottom: 12),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${order.orderNo} • ${order.tableTag.isEmpty ? 'Tanpa Meja' : order.tableTag}',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      formatDateTime(order.createdAt),
                      style: const TextStyle(color: Colors.grey, fontSize: 12),
                    ),
                  ],
                ),
                const Divider(),
                for (final item in items)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${item.qty}x ${item.menuName} '
                          '(${item.orderMode == OrderMode.takeaway ? 'TA' : 'DI'})'
                          '${item.note.isEmpty ? '' : ' • ${item.note}'}',
                        ),
                      ),
                      Text(formatRp(item.lineSubtotal)),
                      IconButton(
                        tooltip: 'Batalkan item (-Stok kembali)',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _cancelOpenItem(order, item),
                        icon: const Icon(
                          Icons.close,
                          size: 18,
                          color: Colors.red,
                        ),
                      ),
                    ],
                  ),
                const Divider(),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Total: ${formatRp(order.totalRevenue)}',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        OutlinedButton.icon(
                          onPressed: () => _addItemToOpenOrder(order),
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('+ Item'),
                        ),
                        TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.red,
                          ),
                          onPressed: () => _voidOrderFlow(order),
                          child: const Text('Void'),
                        ),
                        FilledButton.icon(
                          onPressed: () => _settleOpenBill(order),
                          icon: const Icon(Icons.payments, size: 18),
                          label: const Text('Bayar'),
                        ),
                      ],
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

  Widget _buildHistoryView() {
    final wide = MediaQuery.sizeOf(context).width >= 680;
    final searchField = TextField(
      controller: _searchCtrl,
      decoration: InputDecoration(
        isDense: true,
        prefixIcon: const Icon(Icons.search, size: 20),
        hintText: 'Cari ORD, meja, atau menu...',
        border: const OutlineInputBorder(),
        suffixIcon: _searchCtrl.text.isEmpty
            ? null
            : IconButton(
                icon: const Icon(Icons.clear, size: 18),
                onPressed: () {
                  _searchCtrl.clear();
                  _reloadHistory();
                },
              ),
      ),
      onChanged: (_) => _reloadHistory(),
    );
    final filters = Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        DropdownButton<_HistoryPeriod>(
          value: _historyPeriod,
          items: const [
            DropdownMenuItem(
              value: _HistoryPeriod.today,
              child: Text('Hari Ini'),
            ),
            DropdownMenuItem(value: _HistoryPeriod.week, child: Text('7 Hari')),
            DropdownMenuItem(
              value: _HistoryPeriod.month,
              child: Text('Bulan Ini'),
            ),
            DropdownMenuItem(
              value: _HistoryPeriod.all,
              child: Text('Semua Waktu'),
            ),
          ],
          onChanged: (v) {
            if (v == null) return;
            setState(() => _historyPeriod = v);
            _reloadHistory();
          },
        ),
        DropdownButton<OrderStatus?>(
          value: _historyStatus,
          hint: const Text('Status'),
          items: const [
            DropdownMenuItem(value: null, child: Text('Semua Status')),
            DropdownMenuItem(value: OrderStatus.paid, child: Text('Lunas')),
            DropdownMenuItem(value: OrderStatus.open, child: Text('Open Bill')),
            DropdownMenuItem(value: OrderStatus.voided, child: Text('Void')),
          ],
          onChanged: (v) {
            setState(() => _historyStatus = v);
            _reloadHistory();
          },
        ),
        DropdownButton<PaymentMethod?>(
          value: _historyPayment,
          hint: const Text('Bayar'),
          items: const [
            DropdownMenuItem(value: null, child: Text('Semua Bayar')),
            DropdownMenuItem(value: PaymentMethod.cash, child: Text('Tunai')),
            DropdownMenuItem(value: PaymentMethod.qris, child: Text('QRIS')),
          ],
          onChanged: (v) {
            setState(() => _historyPayment = v);
            _reloadHistory();
          },
        ),
      ],
    );

    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(wide ? 16 : 12, 10, wide ? 16 : 12, 6),
          child: wide
              ? Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(width: 260, child: searchField),
                    filters,
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [searchField, const SizedBox(height: 6), filters],
                ),
        ),
        const Divider(height: 1),
        Expanded(
          child: _historyOrders.isEmpty
              ? const Center(
                  child: Text(
                    'Belum ada riwayat pesanan untuk filter ini.',
                    style: TextStyle(color: Colors.grey),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  itemCount: _historyOrders.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (ctx, idx) {
                    final o = _historyOrders[idx];
                    final payLabel = o.paymentMethod == null
                        ? '-'
                        : (o.paymentMethod == PaymentMethod.cash
                              ? 'Tunai'
                              : 'QRIS');
                    return ListTile(
                      onTap: () => _showOrderDetail(o),
                      title: Row(
                        children: [
                          Text(
                            o.orderNo,
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(width: 8),
                          _statusBadge(o.status),
                          if (o.tableTag.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                o.tableTag,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13),
                              ),
                            ),
                          ],
                        ],
                      ),
                      subtitle: Text(
                        '${formatDateTime(o.paidAt ?? o.createdAt)} • $payLabel',
                      ),
                      trailing: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            formatRp(o.totalRevenue),
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                            ),
                          ),
                          if (o.status == OrderStatus.paid)
                            Text(
                              'Profit ${formatRp(o.grossProfit)}',
                              style: const TextStyle(
                                fontSize: 11,
                                color: Colors.teal,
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
}
