// ponytail: pure Dart Rp & date formatting avoids the `intl` dependency and locale init;
// ceiling: fixed Indonesian formatting (Rp 15.000, dd/MM/yyyy HH:mm); switch to `intl` if multi-currency/locale is needed.

String formatRp(int amount) {
  final negative = amount < 0;
  final digits = amount.abs().toString();
  final buf = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buf.write('.');
    buf.write(digits[i]);
  }
  return '${negative ? '-' : ''}Rp $buf';
}

String formatCompactRp(int amount) {
  final sign = amount < 0 ? '-' : '';
  final abs = amount.abs();
  if (abs >= 1000000) {
    final v = abs / 1000000;
    return '$sign${v == v.roundToDouble() ? v.round() : v.toStringAsFixed(1)}jt';
  }
  if (abs >= 1000) {
    final v = abs / 1000;
    return '$sign${v == v.roundToDouble() ? v.round() : v.toStringAsFixed(1)}rb';
  }
  return '$sign$abs';
}

String formatQty(double qty) {
  if (qty == qty.roundToDouble()) return qty.round().toString();
  final fixed = qty.toStringAsFixed(2);
  return fixed.replaceFirst(RegExp(r'\.?0+$'), '');
}

String _pad2(int n) => n < 10 ? '0$n' : '$n';

String formatDate(int epochMs) {
  final d = DateTime.fromMillisecondsSinceEpoch(epochMs);
  return '${_pad2(d.day)}/${_pad2(d.month)}/${d.year}';
}

String formatDateTime(int epochMs) {
  final d = DateTime.fromMillisecondsSinceEpoch(epochMs);
  return '${_pad2(d.day)}/${_pad2(d.month)}/${d.year} ${_pad2(d.hour)}:${_pad2(d.minute)}';
}

String formatTime(int epochMs) {
  final d = DateTime.fromMillisecondsSinceEpoch(epochMs);
  return '${_pad2(d.hour)}:${_pad2(d.minute)}';
}
