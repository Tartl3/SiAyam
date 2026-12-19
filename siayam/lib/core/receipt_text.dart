import '../data/models.dart';
import 'format.dart';

// ponytail: plain-text receipt & WA formatters reused by clipboard copy today;
// ceiling: no ESC/POS byte formatting; wrap/extend this formatter when adding a 58mm BT printer.

String buildReceiptText(
  OrderRecord order,
  List<OrderItemRecord> items, {
  String storeName = 'SiAyam',
}) {
  final buf = StringBuffer()
    ..writeln('=== $storeName ===')
    ..writeln('No: ${order.orderNo} (${order.status.db})')
    ..writeln('Waktu: ${formatDateTime(order.paidAt ?? order.createdAt)}');
  if (order.tableTag.isNotEmpty) {
    buf.writeln('Meja/Tamu: ${order.tableTag}');
  }
  buf.writeln('--------------------------------');

  var subtotal = 0;
  for (final item in items) {
    if (item.isCanceled) continue;
    subtotal += item.lineSubtotal;
    final modeTag = item.orderMode == OrderMode.takeaway ? '[TA]' : '[DI]';
    buf.writeln(
      '${item.qty}x ${item.menuName} $modeTag  ${formatRp(item.lineSubtotal)}',
    );
    if (item.note.isNotEmpty) {
      buf.writeln('   Catatan: ${item.note}');
    }
  }

  buf.writeln('--------------------------------');
  if (order.discount > 0) {
    buf
      ..writeln('Subtotal : ${formatRp(subtotal)}')
      ..writeln('Diskon   : -${formatRp(order.discount)}');
  }
  buf.writeln('TOTAL    : ${formatRp(order.totalRevenue)}');

  if (order.status == OrderStatus.paid && order.paymentMethod != null) {
    final method = order.paymentMethod == PaymentMethod.cash ? 'Tunai' : 'QRIS';
    buf.writeln('Bayar    : $method');
    if (order.paymentMethod == PaymentMethod.cash) {
      buf
        ..writeln('Diterima : ${formatRp(order.cashReceived)}')
        ..writeln('Kembali  : ${formatRp(order.cashChange)}');
    }
  } else if (order.status == OrderStatus.voided) {
    buf.writeln('VOID     : ${order.voidReason ?? '-'}');
  }
  buf.writeln('Terima kasih!');
  return buf.toString().trimRight();
}

String buildWhatsAppReportText({
  required String storeName,
  required String periodLabel,
  required SalesRecap recap,
  ShiftSummary? shift,
  List<ExpenseRecord> expenses = const [],
}) {
  final buf = StringBuffer()
    ..writeln('*LAPORAN $storeName — $periodLabel*')
    ..writeln('Waktu cetak: ${formatDateTime(DateTime.now().millisecondsSinceEpoch)}')
    ..writeln('')
    ..writeln('*RINGKASAN PENJUALAN*')
    ..writeln('• Transaksi Lunas : ${recap.orderCount}')
    ..writeln('• Omzet Kotor     : ${formatRp(recap.grossRevenue)}');
  if (recap.totalDiscount > 0) {
    buf.writeln('• Diskon          : -${formatRp(recap.totalDiscount)}');
  }
  buf
    ..writeln('• Omzet Bersih    : ${formatRp(recap.netRevenue)}')
    ..writeln('  - Tunai         : ${formatRp(recap.cashRevenue)}')
    ..writeln('  - QRIS          : ${formatRp(recap.qrisRevenue)}')
    ..writeln('• Total HPP       : ${formatRp(recap.totalHpp)}')
    ..writeln(
      '• Gross Profit    : ${formatRp(recap.grossProfit)} (${recap.grossMarginPct.toStringAsFixed(1)}%)',
    )
    ..writeln('• Waste/Rusak     : ${formatRp(recap.wasteCost)}');

  buf
    ..writeln('')
    ..writeln(shift != null ? '*PENGELUARAN & LACI KASIR*' : '*PENGELUARAN*')
    ..writeln('• Belanja Gudang  : ${formatRp(recap.warehouseSpend)}')
    ..writeln('• Biaya OPEX      : ${formatRp(recap.opexTotal)}');
  for (final e in expenses) {
    final src = e.fundingSource == FundingSource.kasKasir
        ? 'Kas Kasir'
        : 'Kas Owner';
    final notePart = e.note.isEmpty ? '' : ' — ${e.note}';
    buf.writeln('  - ${e.category} ($src)$notePart: ${formatRp(e.amount)}');
  }
  if (shift != null) {
    buf
      ..writeln('• Modal Awal Shift: ${formatRp(shift.session.openingCash)}')
      ..writeln('• Estimasi Kas    : ${formatRp(shift.expectedCash)}');
    if (shift.openBillsCount > 0) {
      buf.writeln('• Open Bill Aktif : ${shift.openBillsCount} belum dibayar');
    }
  }

  if (recap.itemRecaps.isNotEmpty) {
    buf
      ..writeln('')
      ..writeln('*TOP MENU TERJUAL*');
    for (final item in recap.itemRecaps.take(5)) {
      buf.writeln(
        '• ${item.menuName}: ${item.qtySold} porsi (${formatRp(item.grossRevenue)})',
      );
    }
  }

  if (recap.lowStockItems.isNotEmpty) {
    buf
      ..writeln('')
      ..writeln('*PERINGATAN STOK MENIPIS*');
    for (final w in recap.lowStockItems) {
      buf.writeln(
        '• ${w.name}: sisa ${formatQty(w.stockBase)} ${w.baseUnit} (min ${formatQty(w.minAlert)})',
      );
    }
  }

  return buf.toString().trimRight();
}
