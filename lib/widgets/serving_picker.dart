import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/serving_info.dart';
import '../utils/a11y_labels.dart';

/// Cup presets with their gram equivalents (1 cup = 240 g).
const _cupPresets = [
  (label: '¼ cup', grams: 60.0),
  (label: '⅓ cup', grams: 80.0),
  (label: '½ cup', grams: 120.0),
  (label: '1 cup', grams: 240.0),
];

/// Chooses a logged food's serving. Controlled: [value] is shown, every change
/// goes to [onChanged], and nothing is saved here.
class ServingPicker extends StatefulWidget {
  const ServingPicker({super.key, required this.value, required this.onChanged});

  final ServingInfo value;
  final ValueChanged<ServingInfo> onChanged;

  @override
  State<ServingPicker> createState() => _ServingPickerState();
}

class _ServingPickerState extends State<ServingPicker> {
  final _gramsController = TextEditingController();
  final _gramsFocus = FocusNode();

  /// Whether the grams field is currently being edited by the user.
  /// When true, we don't overwrite the text from external count changes.
  bool _editing = false;

  double? get _gramsPerServing => widget.value.gramsPerServing;
  bool get _showWeightControls => widget.value.isRecipe && _gramsPerServing != null;

  @override
  void initState() {
    super.initState();
    _syncGramsText();
    _gramsFocus.addListener(_onFocusChange);
  }

  @override
  void didUpdateWidget(ServingPicker old) {
    super.didUpdateWidget(old);
    if (!_editing && old.value.count != widget.value.count) {
      _syncGramsText();
    }
  }

  @override
  void dispose() {
    _gramsFocus.removeListener(_onFocusChange);
    _gramsFocus.dispose();
    _gramsController.dispose();
    super.dispose();
  }

  void _syncGramsText() {
    if (_gramsPerServing == null) return;
    final grams = (_gramsPerServing! * widget.value.count).round();
    _gramsController.text = '$grams';
  }

  void _onFocusChange() {
    if (_gramsFocus.hasFocus) {
      _editing = true;
      _gramsController.selection =
          TextSelection(baseOffset: 0, extentOffset: _gramsController.text.length);
    } else {
      _editing = false;
      // Normalize the displayed text on blur.
      _syncGramsText();
    }
  }

  void _onGramsChanged(String text) {
    final grams = double.tryParse(text);
    if (grams == null || grams <= 0 || _gramsPerServing == null) return;
    final count = (grams / _gramsPerServing!).clamp(ServingInfo.minCount, ServingInfo.maxCount);
    // Round to nearest 0.01 to avoid floating-point noise.
    final rounded = (count * 100).round() / 100;
    widget.onChanged(widget.value.copyWith(count: rounded));
  }

  void _onCupTapped(double cupGrams) {
    if (_gramsPerServing == null) return;
    final count = (cupGrams / _gramsPerServing!).clamp(ServingInfo.minCount, ServingInfo.maxCount);
    final rounded = (count * 100).round() / 100;
    _editing = false;
    widget.onChanged(widget.value.copyWith(count: rounded));
  }

  /// Returns the cup preset grams if the current count matches one exactly.
  double? get _activeCupGrams {
    if (_gramsPerServing == null) return null;
    final currentGrams = (_gramsPerServing! * widget.value.count).round();
    for (final preset in _cupPresets) {
      if (currentGrams == preset.grams.round()) return preset.grams;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final value = widget.value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('Serving', style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
        if (value.isUsda)
          DropdownButton<String>(
            isExpanded: true,
            value: value.portionId,
            items: [
              for (final p in value.portions)
                DropdownMenuItem(
                  value: p.id,
                  child: Text(portionOptionLabel(p.label, p.grams)),
                ),
            ],
            onChanged: (id) {
              if (id != null && id != value.portionId) {
                widget.onChanged(value.copyWith(portionId: id));
              }
            },
          ),
        Row(
          children: [
            Semantics(
              button: true,
              label: 'Fewer servings',
              enabled: value.canDecrease,
              onTap: value.canDecrease
                  ? () {
                      _editing = false;
                      widget.onChanged(value.decreased());
                    }
                  : null,
              excludeSemantics: true,
              child: IconButton(
                tooltip: 'Fewer servings',
                icon: const Icon(Icons.remove_circle_outline),
                onPressed: value.canDecrease
                    ? () {
                        _editing = false;
                        widget.onChanged(value.decreased());
                      }
                    : null,
              ),
            ),
            Semantics(
              value: servingsValue(value.count),
              excludeSemantics: true,
              child: Text(formatCount(value.count), style: theme.textTheme.titleMedium),
            ),
            Semantics(
              button: true,
              label: 'More servings',
              enabled: value.canIncrease,
              onTap: value.canIncrease
                  ? () {
                      _editing = false;
                      widget.onChanged(value.increased());
                    }
                  : null,
              excludeSemantics: true,
              child: IconButton(
                tooltip: 'More servings',
                icon: const Icon(Icons.add_circle_outline),
                onPressed: value.canIncrease
                    ? () {
                        _editing = false;
                        widget.onChanged(value.increased());
                      }
                    : null,
              ),
            ),
            if (!value.isUsda) ...[
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  value.isRecipe && value.gramsPerServing != null
                      ? 'servings (~${value.gramsPerServing!.round()} g each)'
                      : 'servings of what was looked up',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ],
          ],
        ),
        if (_showWeightControls) ...[
          const SizedBox(height: 12),
          _buildCupPresets(theme),
          const SizedBox(height: 8),
          _buildGramsField(theme),
        ],
      ],
    );
  }

  Widget _buildCupPresets(ThemeData theme) {
    final activeCup = _activeCupGrams;
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        for (final preset in _cupPresets)
          ActionChip(
            label: Text(preset.label),
            backgroundColor:
                activeCup == preset.grams ? theme.colorScheme.primaryContainer : null,
            side: activeCup == preset.grams
                ? BorderSide(color: theme.colorScheme.primary)
                : null,
            onPressed: () => _onCupTapped(preset.grams),
          ),
      ],
    );
  }

  Widget _buildGramsField(ThemeData theme) {
    return SizedBox(
      width: 120,
      child: TextField(
        controller: _gramsController,
        focusNode: _gramsFocus,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [
          FilteringTextInputFormatter.allow(RegExp(r'[\d.]')),
        ],
        decoration: const InputDecoration(
          suffixText: 'g',
          isDense: true,
          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          border: OutlineInputBorder(),
        ),
        textInputAction: TextInputAction.done,
        onChanged: _onGramsChanged,
        onSubmitted: (_) {
          _editing = false;
          _syncGramsText();
        },
      ),
    );
  }
}
