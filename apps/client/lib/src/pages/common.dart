import 'package:flutter/widgets.dart';
import 'package:professor_core/professor_core.dart';
import 'package:professor_design_system/professor_design_system.dart';
String asString(Object? value, [String fallback = '']) {
  if (value == null) return fallback;
  final text = value.toString();
  return text.isEmpty ? fallback : text;
}

double asDouble(Object? value, [double fallback = 0]) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '') ?? fallback;
}

String formatMoney(Object? amount, Currency currency, bool arabic, {bool symbol = true}) {
  final Money money = amount is Money
      ? amount
      : amount is num
          ? Money.parse(amount.toString())
          : Money.tryParse(amount?.toString() ?? '') ?? Money.zero;
  return currency.format(money, arabic: arabic, showSymbol: symbol);
}

String localizedRowName(Map<String, dynamic> row, bool arabic, {String key = 'name', String arKey = 'name_ar'}) {
  if (arabic) {
    final ar = asString(row[arKey]);
    if (ar.isNotEmpty) return ar;
  }
  return asString(row[key]);
}

List<Map<String, dynamic>> asListOfMaps(Object? value) {
  if (value is! List) return const [];
  return value.whereType<Map>().map((entry) => Map<String, dynamic>.from(entry)).toList(growable: false);
}

/// Resolves a joined foreign-key name from a PostgREST embedded row.
String embeddedName(Object? embedded, bool arabic) {
  if (embedded is Map) {
    return localizedRowName(Map<String, dynamic>.from(embedded), arabic);
  }
  if (embedded is List && embedded.isNotEmpty && embedded.first is Map) {
    return localizedRowName(Map<String, dynamic>.from(embedded.first as Map), arabic);
  }
  return '';
}

/// Localized invoice status label (maps `partially_paid` to the `partial` key).
String invoiceStatusLabel(BuildContext context, String status, {bool purchase = false}) {
  final normalized = status == 'partially_paid' ? 'partial' : status;
  return context.t('${purchase ? 'purchases' : 'sales'}.status.$normalized');
}

/// Cash and bank asset accounts (postable, non-group).
List<Map<String, dynamic>> paymentAccountsFrom(List<Map<String, dynamic>> accounts) {
  return accounts.where((account) {
    if (asString(account['account_type']) != 'asset' || account['is_group'] == true) return false;
    final subtype = asString(account['subtype']).toLowerCase();
    return subtype == 'cash' || subtype == 'bank';
  }).toList(growable: false);
}

/// Expense accounts (postable, non-group).
List<Map<String, dynamic>> expenseAccountsFrom(List<Map<String, dynamic>> accounts) {
  return accounts
      .where((account) => asString(account['account_type']) == 'expense' && account['is_group'] != true)
      .toList(growable: false);
}

/// Date helpers shared by the client features.
String dateOnly(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

DateTime? parseDate(Object? value) {
  if (value == null) return null;
  if (value is DateTime) return value;
  return DateTime.tryParse(value.toString());
}

String formatDate(Object? value) {
  final parsed = parseDate(value);
  if (parsed == null) return '';
  return dateOnly(parsed.toLocal());
}

/// First and last day for a month, a year, or a custom range.
({DateTime from, DateTime to}) monthRange(DateTime now) => (
      from: DateTime(now.year, now.month, 1),
      to: DateTime(now.year, now.month, now.day),
    );

({DateTime from, DateTime to}) yearRange(DateTime now) => (
      from: DateTime(now.year, 1, 1),
      to: DateTime(now.year, now.month, now.day),
    );
