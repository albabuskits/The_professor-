import 'package:intl/intl.dart';

/// Small, defensive formatting helpers for dynamic JSON rows returned by the
/// backend RPCs (numeric values may arrive as `num` or `String`).
String fmtText(Object? raw, [String fallback = '—']) {
  if (raw == null) return fallback;
  final text = raw.toString().trim();
  return text.isEmpty ? fallback : text;
}

DateTime? parseDate(Object? raw) {
  if (raw == null) return null;
  if (raw is DateTime) return raw;
  final text = raw.toString().trim();
  if (text.isEmpty) return null;
  return DateTime.tryParse(text);
}

String fmtDate(Object? raw, [String fallback = '—']) {
  final date = parseDate(raw);
  return date == null ? fallback : DateFormat('yyyy-MM-dd').format(date.toLocal());
}

String fmtDateTime(Object? raw, [String fallback = '—']) {
  final date = parseDate(raw);
  return date == null ? fallback : DateFormat('yyyy-MM-dd HH:mm').format(date.toLocal());
}

int asInt(Object? raw, [int fallback = 0]) {
  if (raw == null) return fallback;
  if (raw is int) return raw;
  if (raw is num) return raw.toInt();
  return int.tryParse(raw.toString()) ?? fallback;
}

double asDouble(Object? raw, [double fallback = 0]) {
  if (raw == null) return fallback;
  if (raw is num) return raw.toDouble();
  return double.tryParse(raw.toString()) ?? fallback;
}

bool asBool(Object? raw, [bool fallback = false]) {
  if (raw == null) return fallback;
  if (raw is bool) return raw;
  final text = raw.toString().toLowerCase();
  if (text == 'true' || text == 't' || text == '1') return true;
  if (text == 'false' || text == 'f' || text == '0') return false;
  return fallback;
}

String fmtNumber(num value, {int decimals = 2}) {
  final negative = value < 0;
  final fixed = value.abs().toStringAsFixed(decimals);
  final parts = fixed.split('.');
  final digits = parts.first;
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
    buffer.write(digits[i]);
  }
  final body = parts.length > 1 ? '$buffer.${parts[1]}' : buffer.toString();
  return negative ? '-$body' : body;
}

String fmtAmount(Object? raw, {int decimals = 2, String fallback = '—'}) {
  if (raw == null) return fallback;
  final text = raw.toString().trim();
  if (text.isEmpty) return fallback;
  final value = double.tryParse(text);
  if (value == null) return text;
  return fmtNumber(value, decimals: decimals);
}

Map<String, dynamic> asMap(Object? raw) {
  if (raw is Map<String, dynamic>) return raw;
  if (raw is Map) return Map<String, dynamic>.from(raw);
  return <String, dynamic>{};
}

List<Map<String, dynamic>> asMapList(Object? raw) {
  if (raw is List) {
    return raw.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList(growable: false);
  }
  return const [];
}

/// Reads a limit value; null means unlimited on the backend.
String limitLabel(Object? raw) {
  if (raw == null) return '∞';
  final value = asInt(raw, -1);
  if (value < 0) return '∞';
  return value.toString();
}
