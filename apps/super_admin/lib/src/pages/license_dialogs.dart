import 'package:flutter/material.dart';
import 'package:professor_design_system/professor_design_system.dart';

import '../utils.dart';
import 'dialogs.dart';

String _iso(DateTime? value) => value?.toUtc().toIso8601String() ?? '';

/// Parses an optional positive integer input; returns `null` for empty and
/// throws [FormatException] for invalid text.
int? parseOptionalInt(String raw, {bool allowZero = true}) {
  final text = normalizeDigits(raw).trim();
  if (text.isEmpty) return null;
  final value = int.tryParse(text);
  if (value == null || value < (allowZero ? 0 : 1)) throw const FormatException();
  return value;
}

class IssueLicenseInput {
  const IssueLicenseInput({
    required this.planCode,
    required this.licenseType,
    this.startsAt,
    this.expiresAt,
    this.graceDays,
    this.maxUsers,
    this.maxBranches,
    this.maxWarehouses,
    this.maxDevices,
    this.autoRenew = false,
    this.notes,
    this.supersede = false,
  });

  final String planCode;
  final String licenseType;
  final DateTime? startsAt;
  final DateTime? expiresAt;
  final int? graceDays;
  final int? maxUsers;
  final int? maxBranches;
  final int? maxWarehouses;
  final int? maxDevices;
  final bool autoRenew;
  final String? notes;
  final bool supersede;
}

Future<IssueLicenseInput?> showIssueLicenseDialog(
  BuildContext context, {
  required List<Map<String, dynamic>> plans,
  String? initialPlanCode,
}) {
  return showAppDialog<IssueLicenseInput>(
    context,
    title: context.t('admin.issue_license'),
    builder: (ctx) => _IssueLicenseDialog(plans: plans, initialPlanCode: initialPlanCode),
  );
}

class _IssueLicenseDialog extends StatefulWidget {
  const _IssueLicenseDialog({required this.plans, this.initialPlanCode});

  final List<Map<String, dynamic>> plans;
  final String? initialPlanCode;

  @override
  State<_IssueLicenseDialog> createState() => _IssueLicenseDialogState();
}

class _IssueLicenseDialogState extends State<_IssueLicenseDialog> {
  final _formKey = GlobalKey<FormState>();
  late String _planCode;
  String _licenseType = 'paid';
  DateTime? _startsAt;
  DateTime? _expiresAt;
  bool _autoRenew = false;
  bool _supersede = true;
  final _grace = TextEditingController();
  final _users = TextEditingController();
  final _branches = TextEditingController();
  final _warehouses = TextEditingController();
  final _devices = TextEditingController();
  final _notes = TextEditingController();

  @override
  void initState() {
    super.initState();
    final initial = widget.initialPlanCode;
    if (initial != null && widget.plans.any((p) => p['code'] == initial)) {
      _planCode = initial;
    } else if (widget.plans.isNotEmpty) {
      _planCode = fmtText(widget.plans.first['code'], '');
    } else {
      _planCode = '';
    }
  }

  @override
  void dispose() {
    _grace.dispose();
    _users.dispose();
    _branches.dispose();
    _warehouses.dispose();
    _devices.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _pick({required bool start}) async {
    final picked = await pickDate(context, initial: start ? _startsAt : _expiresAt);
    if (picked == null || !mounted) return;
    setState(() {
      if (start) {
        _startsAt = picked;
      } else {
        _expiresAt = picked;
      }
    });
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if (widget.plans.isEmpty) {
      showAppSnack(context, context.t('admin.no_plans'), kind: AppBannerKind.warning);
      return;
    }
    if (_startsAt != null && _expiresAt != null && !_expiresAt!.isAfter(_startsAt!)) {
      showAppSnack(context, 'Expiry must be after the start date', kind: AppBannerKind.error);
      return;
    }
    final grace = int.tryParse(normalizeDigits(_grace.text).trim());
    if (grace != null && (grace < 0 || grace > 365)) {
      showAppSnack(context, 'Grace days must be between 0 and 365', kind: AppBannerKind.error);
      return;
    }
    try {
      final input = IssueLicenseInput(
        planCode: _planCode,
        licenseType: _licenseType,
        startsAt: _startsAt,
        expiresAt: _expiresAt,
        graceDays: grace,
        maxUsers: parseOptionalInt(_users.text),
        maxBranches: parseOptionalInt(_branches.text),
        maxWarehouses: parseOptionalInt(_warehouses.text),
        maxDevices: parseOptionalInt(_devices.text),
        autoRenew: _autoRenew,
        notes: _notes.text.trim().isEmpty ? null : _notes.text.trim(),
        supersede: _supersede,
      );
      Navigator.of(context).pop(input);
    } on FormatException {
      showAppSnack(context, 'Limits must be whole numbers (0 or more)', kind: AppBannerKind.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final plans = widget.plans;
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (plans.isEmpty)
            AppBanner(message: context.t('admin.no_plans'), kind: AppBannerKind.warning)
          else
            AppDropdownField<String>(
              label: context.t('auth.plan'),
              value: _planCode.isEmpty ? null : _planCode,
              items: [
                for (final plan in plans)
                  DropdownMenuItem<String>(
                    value: fmtText(plan['code'], ''),
                    child: Text('${fmtText(plan['name'])} (${fmtText(plan['code'])})'),
                  ),
              ],
              onChanged: (value) => setState(() => _planCode = value ?? ''),
              validator: (value) => value == null || value.isEmpty ? context.t('common.required') : null,
            ),
          const SizedBox(height: 12),
          AppDropdownField<String>(
            label: context.t('admin.license_type'),
            value: _licenseType,
            items: [
              for (final type in const ['paid', 'trial', 'internal'])
                DropdownMenuItem<String>(value: type, child: Text(context.t('admin.license_type.$type'))),
            ],
            onChanged: (value) => setState(() => _licenseType = value ?? 'paid'),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              _DateButton(
                label: context.t('admin.starts_at'),
                value: _startsAt,
                onPick: () => _pick(start: true),
                onClear: () => setState(() => _startsAt = null),
              ),
              _DateButton(
                label: context.t('admin.expires_at'),
                value: _expiresAt,
                onPick: () => _pick(start: false),
                onClear: () => setState(() => _expiresAt = null),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _numField(_grace, context.t('admin.grace_days')),
              _numField(_users, context.t('admin.max_users')),
              _numField(_branches, context.t('admin.max_branches')),
              _numField(_warehouses, context.t('admin.max_warehouses')),
              _numField(_devices, context.t('admin.max_devices')),
            ],
          ),
          const SizedBox(height: 8),
          AppTextField(label: context.t('common.notes'), controller: _notes, maxLines: 2),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(context.t('admin.auto_renew')),
            value: _autoRenew,
            onChanged: (value) => setState(() => _autoRenew = value),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _supersede,
            onChanged: (value) => setState(() => _supersede = value ?? false),
            title: Text(context.t('admin.supersede')),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(context.t('common.cancel'))),
              const SizedBox(width: 8),
              AppButton(label: context.t('admin.issue_license'), icon: Icons.key_rounded, onPressed: _submit),
            ],
          ),
        ],
      ),
    );
  }

  Widget _numField(TextEditingController controller, String label) {
    return SizedBox(
      width: 150,
      child: AppTextField(
        label: label,
        controller: controller,
        keyboardType: TextInputType.number,
      ),
    );
  }
}

class _DateButton extends StatelessWidget {
  const _DateButton({required this.label, required this.value, required this.onPick, required this.onClear});

  final String label;
  final DateTime? value;
  final VoidCallback onPick;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return InputChip(
      avatar: const Icon(Icons.event_rounded, size: 16),
      label: Text('$label: ${value == null ? '—' : fmtDate(value)}'),
      onPressed: onPick,
      onDeleted: value == null ? null : onClear,
      deleteIcon: value == null ? null : const Icon(Icons.close_rounded, size: 16),
    );
  }
}

// ---------------------------------------------------------------------------
// Extend licence
// ---------------------------------------------------------------------------
class ExtendLicenseInput {
  const ExtendLicenseInput({this.days, this.newExpiresAt});

  final int? days;
  final DateTime? newExpiresAt;
}

Future<ExtendLicenseInput?> showExtendLicenseDialog(BuildContext context, {DateTime? currentExpiry}) {
  return showAppDialog<ExtendLicenseInput>(
    context,
    title: context.t('admin.extend_license'),
    builder: (ctx) => _ExtendLicenseDialog(currentExpiry: currentExpiry),
  );
}

class _ExtendLicenseDialog extends StatefulWidget {
  const _ExtendLicenseDialog({this.currentExpiry});

  final DateTime? currentExpiry;

  @override
  State<_ExtendLicenseDialog> createState() => _ExtendLicenseDialogState();
}

class _ExtendLicenseDialogState extends State<_ExtendLicenseDialog> {
  final _days = TextEditingController();
  DateTime? _newDate;

  @override
  void dispose() {
    _days.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.currentExpiry != null)
          InfoRow(label: context.t('admin.expires_at'), value: fmtDate(widget.currentExpiry), icon: Icons.event_rounded),
        const SizedBox(height: 12),
        AppTextField(
          label: context.t('admin.days'),
          controller: _days,
          keyboardType: TextInputType.number,
          helperText: '1 – 3660',
        ),
        const SizedBox(height: 12),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: InputChip(
            avatar: const Icon(Icons.event_available_rounded, size: 16),
            label: Text(_newDate == null ? context.t('admin.expires_at') : fmtDate(_newDate)),
            onPressed: () async {
              final picked = await pickDate(context, initial: _newDate ?? widget.currentExpiry);
              if (picked != null && mounted) setState(() => _newDate = picked);
            },
            onDeleted: _newDate == null ? null : () => setState(() => _newDate = null),
            deleteIcon: _newDate == null ? null : const Icon(Icons.close_rounded, size: 16),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '${context.t('common.from')} ${context.t('common.to')}: ${context.t('admin.days')} / ${context.t('admin.expires_at')}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(context.t('common.cancel'))),
            const SizedBox(width: 8),
            AppButton(
              label: context.t('admin.extend_license'),
              onPressed: () {
                final daysText = normalizeDigits(_days.text).trim();
                if (daysText.isNotEmpty && _newDate != null) {
                  showAppSnack(context, 'Choose either days or a new expiry date, not both', kind: AppBannerKind.warning);
                  return;
                }
                if (daysText.isEmpty && _newDate == null) {
                  showAppSnack(context, context.t('common.required'), kind: AppBannerKind.warning);
                  return;
                }
                if (daysText.isNotEmpty) {
                  final days = int.tryParse(daysText);
                  if (days == null || days < 1 || days > 3660) {
                    showAppSnack(context, 'Days must be between 1 and 3660', kind: AppBannerKind.error);
                    return;
                  }
                  Navigator.of(context).pop(ExtendLicenseInput(days: days));
                } else {
                  Navigator.of(context).pop(ExtendLicenseInput(newExpiresAt: _newDate));
                }
              },
            ),
          ],
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Update licence (limits / grace / expiry / notes / auto renew)
// ---------------------------------------------------------------------------
Future<Map<String, dynamic>?> showUpdateLicenseDialog(BuildContext context, Map<String, dynamic> license) {
  return showAppDialog<Map<String, dynamic>>(
    context,
    title: '${context.t('common.edit')} ${context.t('admin.license')}',
    builder: (ctx) => _UpdateLicenseDialog(license: license),
  );
}

class _UpdateLicenseDialog extends StatefulWidget {
  const _UpdateLicenseDialog({required this.license});

  final Map<String, dynamic> license;

  @override
  State<_UpdateLicenseDialog> createState() => _UpdateLicenseDialogState();
}

class _UpdateLicenseDialogState extends State<_UpdateLicenseDialog> {
  late final TextEditingController _users;
  late final TextEditingController _branches;
  late final TextEditingController _warehouses;
  late final TextEditingController _devices;
  late final TextEditingController _grace;
  late final TextEditingController _notes;
  late bool _autoRenew;
  DateTime? _expiresAt;

  static String _numText(Object? value) => value == null ? '' : asInt(value).toString();

  @override
  void initState() {
    super.initState();
    final l = widget.license;
    _users = TextEditingController(text: _numText(l['max_users']));
    _branches = TextEditingController(text: _numText(l['max_branches']));
    _warehouses = TextEditingController(text: _numText(l['max_warehouses']));
    _devices = TextEditingController(text: _numText(l['max_devices']));
    _grace = TextEditingController(text: _numText(l['grace_days'] ?? 7));
    _notes = TextEditingController(text: fmtText(l['notes'], ''));
    _autoRenew = asBool(l['auto_renew']);
    _expiresAt = parseDate(l['expires_at']);
  }

  @override
  void dispose() {
    _users.dispose();
    _branches.dispose();
    _warehouses.dispose();
    _devices.dispose();
    _grace.dispose();
    _notes.dispose();
    super.dispose();
  }

  void _submit() {
    try {
      final grace = int.tryParse(normalizeDigits(_grace.text).trim()) ?? 7;
      if (grace < 0 || grace > 365) {
        showAppSnack(context, 'Grace days must be between 0 and 365', kind: AppBannerKind.error);
        return;
      }
      final changes = <String, dynamic>{
        'max_users': parseOptionalInt(_users.text),
        'max_branches': parseOptionalInt(_branches.text),
        'max_warehouses': parseOptionalInt(_warehouses.text),
        'max_devices': parseOptionalInt(_devices.text),
        'grace_days': grace,
        'auto_renew': _autoRenew,
        'notes': _notes.text.trim().isEmpty ? null : _notes.text.trim(),
        if (_expiresAt != null) 'expires_at': _iso(_expiresAt),
      };
      Navigator.of(context).pop(changes);
    } on FormatException {
      showAppSnack(context, 'Limits must be whole numbers (0 or more)', kind: AppBannerKind.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            _field(_users, context.t('admin.max_users')),
            _field(_branches, context.t('admin.max_branches')),
            _field(_warehouses, context.t('admin.max_warehouses')),
            _field(_devices, context.t('admin.max_devices')),
            _field(_grace, context.t('admin.grace_days')),
          ],
        ),
        const SizedBox(height: 12),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: InputChip(
            avatar: const Icon(Icons.event_rounded, size: 16),
            label: Text('${context.t('admin.expires_at')}: ${fmtDate(_expiresAt)}'),
            onPressed: () async {
              final picked = await pickDate(context, initial: _expiresAt);
              if (picked != null && mounted) setState(() => _expiresAt = picked);
            },
            onDeleted: _expiresAt == null ? null : () => setState(() => _expiresAt = null),
            deleteIcon: _expiresAt == null ? null : const Icon(Icons.close_rounded, size: 16),
          ),
        ),
        const SizedBox(height: 8),
        AppTextField(label: context.t('common.notes'), controller: _notes, maxLines: 2),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _autoRenew,
          onChanged: (value) => setState(() => _autoRenew = value),
          title: Text(context.t('admin.auto_renew')),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(context.t('common.cancel'))),
            const SizedBox(width: 8),
            AppButton(label: context.t('common.save'), onPressed: _submit),
          ],
        ),
      ],
    );
  }

  Widget _field(TextEditingController controller, String label) {
    return SizedBox(
      width: 150,
      child: AppTextField(label: label, controller: controller, keyboardType: TextInputType.number),
    );
  }
}

// ---------------------------------------------------------------------------
// Change plan picker
// ---------------------------------------------------------------------------
Future<String?> showPlanPickerDialog(
  BuildContext context, {
  required List<Map<String, dynamic>> plans,
  String? currentPlanCode,
}) {
  return showDialog<String>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: Text(ctx.t('admin.change_plan')),
      children: [
        if (plans.isEmpty)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(ctx.t('admin.no_plans')),
          ),
        for (final plan in plans)
          SimpleDialogOption(
            onPressed: () => Navigator.of(ctx).pop(fmtText(plan['code'], '')),
            child: Row(
              children: [
                Icon(
                  plan['code'] == currentPlanCode ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(child: Text('${fmtText(plan['name'])} (${fmtText(plan['code'])})')),
                Text(fmtAmount(plan['price'])),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(ctx.t('common.cancel'))),
          ),
        ),
      ],
    ),
  );
}
