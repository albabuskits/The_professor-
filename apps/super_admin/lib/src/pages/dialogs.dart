import 'package:flutter/material.dart';
import 'package:professor_design_system/professor_design_system.dart';

/// Prompts for an optional/required reason. Returns `null` when cancelled.
Future<String?> showReasonDialog(
  BuildContext context, {
  required String title,
  String? hint,
  bool required = true,
  String? confirmLabel,
}) {
  return showDialog<String>(
    context: context,
    builder: (ctx) => _ReasonDialog(
      title: title,
      hint: hint,
      required: required,
      confirmLabel: confirmLabel,
    ),
  );
}

class _ReasonDialog extends StatefulWidget {
  const _ReasonDialog({required this.title, this.hint, this.required = true, this.confirmLabel});

  final String title;
  final String? hint;
  final bool required;
  final String? confirmLabel;

  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<_ReasonDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final canSubmit = !widget.required || _controller.text.trim().isNotEmpty;
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppSpacing.radiusLg)),
      title: Text(widget.title),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: AppTextField(
          label: context.t('admin.reason'),
          hint: widget.hint,
          controller: _controller,
          maxLines: 3,
          autofocus: true,
          onChanged: (_) => setState(() {}),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(context.t('common.cancel'))),
        FilledButton(
          onPressed: canSubmit ? () => Navigator.of(context).pop(_controller.text.trim()) : null,
          child: Text(widget.confirmLabel ?? context.t('common.confirm')),
        ),
      ],
    );
  }
}

/// Date picker constrained to sensible licence ranges.
Future<DateTime?> pickDate(BuildContext context, {DateTime? initial, DateTime? first, DateTime? last}) {
  final now = DateTime.now();
  final start = first ?? DateTime(now.year - 5);
  final end = last ?? DateTime(now.year + 20);
  var seed = initial ?? now;
  if (seed.isBefore(start)) seed = start;
  if (seed.isAfter(end)) seed = end;
  return showDatePicker(context: context, initialDate: seed, firstDate: start, lastDate: end);
}

/// Parses a decimal input allowing Arabic-Indic digits and thousands commas.
double? parseDecimalInput(String raw) {
  final normalized = normalizeDigits(raw).trim().replaceAll(',', '').replaceAll('\u066B', '.');
  if (normalized.isEmpty) return null;
  return double.tryParse(normalized);
}

/// Converts Arabic-Indic digits to ASCII digits.
String normalizeDigits(String raw) {
  const arabic = '٠١٢٣٤٥٦٧٨٩';
  const persian = '۰۱۲۳۴۵۶۷۸۹';
  final buffer = StringBuffer();
  for (final rune in raw.runes) {
    final ch = String.fromCharCode(rune);
    final a = arabic.indexOf(ch);
    if (a >= 0) {
      buffer.write(a);
      continue;
    }
    final p = persian.indexOf(ch);
    buffer.write(p >= 0 ? p : ch);
  }
  return buffer.toString();
}
