/// A column in a [ReportTable].
class ReportColumn {
  const ReportColumn({required this.key, required this.label, this.numeric = false, this.width});

  final String key;
  final String label;
  final bool numeric;
  final double? width;
}

/// A tabular section of a [ReportDocument].
class ReportTable {
  const ReportTable({
    required this.title,
    required this.columns,
    required this.rows,
    this.totals = const {},
    this.sheetName,
  });

  final String title;
  final List<ReportColumn> columns;
  final List<Map<String, Object?>> rows;

  /// Optional totals row rendered at the bottom (`key` → value).
  final Map<String, Object?> totals;
  final String? sheetName;

  String cell(int rowIndex, ReportColumn column) {
    final value = rows[rowIndex][column.key];
    return formatValue(value);
  }

  static String formatValue(Object? value) {
    if (value == null) return '';
    if (value is DateTime) {
      final y = value.year.toString().padLeft(4, '0');
      final m = value.month.toString().padLeft(2, '0');
      final d = value.day.toString().padLeft(2, '0');
      return '$y-$m-$d';
    }
    return value.toString();
  }
}

/// A printable report / invoice-like document with metadata and one or more
/// tables.
class ReportDocument {
  const ReportDocument({
    required this.title,
    this.subtitle,
    this.meta = const {},
    required this.tables,
    this.footer,
    this.currencyCode = 'YER',
    this.isRtl = false,
  });

  final String title;
  final String? subtitle;

  /// Label/value pairs shown under the title (invoice no, party, date…).
  final Map<String, String> meta;
  final List<ReportTable> tables;
  final String? footer;
  final String currencyCode;
  final bool isRtl;

  ReportTable? get primaryTable => tables.isEmpty ? null : tables.first;
}

/// Simple output file descriptor.
class ReportFile {
  const ReportFile({required this.filename, required this.mimeType, required this.bytes});

  final String filename;
  final String mimeType;
  final List<int> bytes;

  int get length => bytes.length;
}
