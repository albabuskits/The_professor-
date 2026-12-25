import 'dart:convert';
import 'dart:typed_data';

import 'package:csv/csv.dart';
import 'package:excel/excel.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'document.dart';

/// CSV export with UTF-8 BOM so Excel opens Arabic text correctly.
class CsvExporter {
  const CsvExporter();

  String build(ReportDocument document, {ReportTable? table, bool bom = true}) {
    final target = table ?? document.primaryTable;
    final rows = <List<Object?>>[];
    if (target != null) {
      rows.add(target.columns.map((c) => c.label).toList());
      for (final row in target.rows) {
        rows.add(target.columns.map((c) => row[c.key] ?? '').toList());
      }
      if (target.totals.isNotEmpty) {
        rows.add(target.columns.map((c) => target.totals[c.key] ?? '').toList());
      }
    }
    // Normalise to LF (the csv package defaults to CRLF) for deterministic output.
    final csv = const ListToCsvConverter().convert(rows).replaceAll('\r\n', '\n');
    return bom ? '\uFEFF$csv' : csv;
  }

  ReportFile export(ReportDocument document, {String? filename, ReportTable? table}) => ReportFile(
        filename: filename ?? '${_slug(document.title)}.csv',
        mimeType: 'text/csv',
        bytes: utf8.encode(build(document, table: table)),
      );
}

/// Excel (.xlsx) export: one sheet per table, using the `excel` package.
class ExcelExporter {
  const ExcelExporter();

  ReportFile export(ReportDocument document, {String? filename}) {
    final excel = Excel.createExcel();
    final defaultSheet = excel.getDefaultSheet();
    var sheetIndex = 0;
    final usedNames = <String>{};
    for (final table in document.tables) {
      sheetIndex++;
      var name = _sheetName(table.sheetName ?? document.title);
      if (usedNames.contains(name)) name = '$name $sheetIndex';
      usedNames.add(name);
      final sheet = excel[name];
      sheet.appendRow([TextCellValue(document.title)]);
      if (document.subtitle != null) sheet.appendRow([TextCellValue(document.subtitle!)]);
      for (final entry in document.meta.entries) {
        sheet.appendRow([TextCellValue(entry.key), TextCellValue(entry.value)]);
      }
      if (document.meta.isNotEmpty) sheet.appendRow([]);
      sheet.appendRow([for (final c in table.columns) TextCellValue(c.label)]);
      for (final row in table.rows) {
        sheet.appendRow([
          for (final c in table.columns) _cell(row[c.key]),
        ]);
      }
      if (table.totals.isNotEmpty) {
        sheet.appendRow([
          for (final c in table.columns) _cell(table.totals[c.key]),
        ]);
      }
    }
    if (usedNames.isNotEmpty && defaultSheet != null && !usedNames.contains(defaultSheet)) {
      excel.delete(defaultSheet);
      excel.setDefaultSheet(usedNames.first);
    }
    final bytes = excel.save();
    return ReportFile(
      filename: filename ?? '${_slug(document.title)}.xlsx',
      mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      bytes: Uint8List.fromList(bytes ?? <int>[]),
    );
  }

  CellValue? _cell(Object? value) {
    if (value == null) return null;
    if (value is int) return IntCellValue(value);
    if (value is double) return DoubleCellValue(value);
    if (value is num) return DoubleCellValue(value.toDouble());
    if (value is DateTime) return TextCellValue(ReportTable.formatValue(value));
    return TextCellValue(value.toString());
  }

  String _sheetName(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'[\\/*?:\[\]]'), ' ').trim();
    final name = cleaned.isEmpty ? 'Report' : cleaned;
    return name.length > 31 ? name.substring(0, 31) : name;
  }
}

/// Font set supplied by the app (Cairo) so PDFs render Arabic correctly.
class PdfFonts {
  const PdfFonts({required this.base, this.bold});

  final pw.Font base;
  final pw.Font? bold;
}

/// PDF export using the `pdf` package. If no [fonts] are supplied the built-in
/// Helvetica font is used (Latin text only).
class PdfExporter {
  const PdfExporter({this.fonts});

  final PdfFonts? fonts;

  Future<ReportFile> export(ReportDocument document, {String? filename}) async {
    final theme = fonts == null
        ? null
        : pw.ThemeData.withFont(base: fonts!.base, bold: fonts!.bold ?? fonts!.base);
    final bytes = await _build(document, theme);
    return ReportFile(
      filename: filename ?? '${_slug(document.title)}.pdf',
      mimeType: 'application/pdf',
      bytes: bytes,
    );
  }

  Future<Uint8List> _build(ReportDocument document, pw.ThemeData? theme) async {
    final doc = pw.Document();
    final headerStyle = pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold, color: PdfColors.indigo900);
    final labelStyle = pw.TextStyle(fontSize: 9, color: PdfColors.grey700);
    final textStyle = pw.TextStyle(fontSize: 10);
    final cellStyle = pw.TextStyle(fontSize: 9);

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        textDirection: document.isRtl ? pw.TextDirection.rtl : pw.TextDirection.ltr,
        theme: theme,
        footer: (context) => pw.Container(
          alignment: pw.Alignment.centerRight,
          margin: const pw.EdgeInsets.only(top: 8),
          child: pw.Text(
            '${document.footer ?? document.title}  •  Page ${context.pageNumber} of ${context.pagesCount}',
            style: labelStyle,
          ),
        ),
        build: (context) => [
          pw.Header(
            level: 0,
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(document.title, style: headerStyle),
                if (document.subtitle != null) pw.Text(document.subtitle!, style: labelStyle),
              ],
            ),
          ),
          if (document.meta.isNotEmpty)
            pw.Wrap(
              spacing: 16,
              runSpacing: 4,
              children: [
                for (final entry in document.meta.entries)
                  pw.Text('${entry.key}: ${entry.value}', style: textStyle),
              ],
            ),
          pw.SizedBox(height: 12),
          for (final table in document.tables) ...[
            pw.Text(table.title, style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 6),
            pw.TableHelper.fromTextArray(
              headers: table.columns.map((c) => c.label).toList(),
              data: table.rows.map((row) => table.columns.map((c) => ReportTable.formatValue(row[c.key])).toList()).toList(),
              cellStyle: cellStyle,
              headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
              headerDecoration: const pw.BoxDecoration(color: PdfColors.indigo900),
              oddRowDecoration: const pw.BoxDecoration(color: PdfColors.grey100),
              cellAlignments: {
                for (var i = 0; i < table.columns.length; i++)
                  i: table.columns[i].numeric ? pw.Alignment.centerRight : pw.Alignment.centerLeft,
              },
            ),
            if (table.totals.isNotEmpty) ...[
              pw.SizedBox(height: 6),
              pw.Container(
                alignment: pw.Alignment.centerRight,
                child: pw.Text(
                  table.columns
                      .where((c) => table.totals.containsKey(c.key))
                      .map((c) => '${c.label}: ${ReportTable.formatValue(table.totals[c.key])}')
                      .join('     '),
                  style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
                ),
              ),
            ],
            pw.SizedBox(height: 16),
          ],
        ],
      ),
    );
    return doc.save();
  }
}

String _slug(String raw) {
  final cleaned = raw.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9\u0600-\u06FF]+'), '-');
  final trimmed = cleaned.replaceAll(RegExp(r'^-+|-+$'), '');
  return trimmed.isEmpty ? 'report' : trimmed;
}
