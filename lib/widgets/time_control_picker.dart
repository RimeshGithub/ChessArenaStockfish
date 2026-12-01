import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../chess/time_control.dart';
import '../theme/app_theme.dart';

/// Chooses between untimed classical play, a preset (Bullet / Blitz / Rapid)
/// and a custom time. [value] null means untimed.
///
/// Only [value] at construction time is used to seed the selection; after
/// that the picker owns its state and reports changes via [onChanged].
class TimeControlPicker extends StatefulWidget {
  const TimeControlPicker({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final TimeControl? value;
  final ValueChanged<TimeControl?> onChanged;

  @override
  State<TimeControlPicker> createState() => _TimeControlPickerState();
}

class _TimeControlPickerState extends State<TimeControlPicker> {
  late TimeControl? _value = widget.value;
  late bool _customSelected = widget.value != null && !widget.value!.isPreset;

  late final _minutesCtrl = TextEditingController(
    text: ((widget.value ?? TimeControl.blitz5).initialMs ~/ 60000)
        .clamp(1, TimeControl.customMaxMinutes)
        .toString(),
  );
  late final _incrementCtrl = TextEditingController(
    text: ((widget.value?.incrementMs ?? 0) ~/ 1000)
        .clamp(0, TimeControl.customMaxIncrementSeconds)
        .toString(),
  );

  @override
  void dispose() {
    _minutesCtrl.dispose();
    _incrementCtrl.dispose();
    super.dispose();
  }

  void _select(TimeControl? tc, {bool custom = false}) {
    setState(() {
      _value = tc;
      _customSelected = custom;
    });
    widget.onChanged(tc);
  }

  void _selectCustom() => _applyCustom(custom: true);

  /// Reads the two fields, clamps them into range and reports the result.
  void _applyCustom({bool custom = true}) {
    final minutes = (int.tryParse(_minutesCtrl.text) ?? 1)
        .clamp(1, TimeControl.customMaxMinutes)
        .toInt();
    final inc = (int.tryParse(_incrementCtrl.text) ?? 0)
        .clamp(0, TimeControl.customMaxIncrementSeconds)
        .toInt();
    _select(TimeControl.minutes(minutes, inc), custom: custom);
  }

  ChoiceChip _chip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
    IconData? icon,
  }) {
    return ChoiceChip(
      avatar: icon == null ? null : Icon(icon, size: 16),
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      selectedColor: AppColors.gold.withValues(alpha: 0.22),
      backgroundColor: AppColors.surfaceHigh.withValues(alpha: 0.5),
      side: BorderSide(
        color: selected ? AppColors.gold : AppColors.outline,
        width: selected ? 1.6 : 1,
      ),
      labelStyle: TextStyle(
        fontWeight: FontWeight.w700,
        color: selected ? AppColors.gold : AppColors.textPrimary,
      ),
      onSelected: (_) => onTap(),
    );
  }

  Widget _group(TimeCategory cat) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          SizedBox(
            width: 64,
            child: Text(
              cat.label,
              style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textMuted),
            ),
          ),
          Expanded(
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final tc in TimeControl.presets[cat]!)
                  _chip(
                    label: tc.label,
                    selected: !_customSelected && _value == tc,
                    onTap: () => _select(tc),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _numberField({
    required String label,
    required TextEditingController controller,
    required int max,
  }) {
    return Expanded(
      child: TextField(
        controller: controller,
        keyboardType: TextInputType.number,
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(3),
        ],
        decoration: InputDecoration(
          labelText: label,
          helperText: 'max $max',
          isDense: true,
        ),
        onChanged: (_) => _applyCustom(),
      ),
    );
  }

  String get _summary {
    final tc = _value;
    if (tc == null) return 'No clocks — play as long as you like.';
    final inc = tc.incrementMs ~/ 1000;
    final base = tc.initialMs % 60000 == 0
        ? '${tc.initialMs ~/ 60000} min'
        : '${tc.initialMs ~/ 1000} s';
    return '${tc.fullLabel}: $base each'
        '${inc > 0 ? ', +$inc s per move' : ', no increment'}.';
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            _chip(
              label: 'Untimed',
              icon: Icons.all_inclusive_rounded,
              selected: _value == null,
              onTap: () => _select(null),
            ),
            _chip(
              label: 'Custom',
              icon: Icons.tune_rounded,
              selected: _customSelected,
              onTap: _selectCustom,
            ),
          ],
        ),
        const SizedBox(height: 12),
        for (final cat in TimeControl.presets.keys) _group(cat),
        if (_customSelected) ...[
          const SizedBox(height: 2),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _numberField(
                label: 'Minutes per side',
                controller: _minutesCtrl,
                max: TimeControl.customMaxMinutes,
              ),
              const SizedBox(width: 12),
              _numberField(
                label: 'Increment (sec)',
                controller: _incrementCtrl,
                max: TimeControl.customMaxIncrementSeconds,
              ),
            ],
          ),
        ],
        const SizedBox(height: 4),
        Text(_summary,
            style: const TextStyle(fontSize: 13, color: AppColors.textMuted)),
      ],
    );
  }
}
