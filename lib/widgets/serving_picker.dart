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

    if (value.isUsda) return _buildUsdaLayout(theme, value);
    if (_showWeightControls) return _buildRecipeWeightLayout(theme, value);
    return _buildSimpleLayout(theme, value);
  }

  /// USDA foods: dropdown + stepper (unchanged from before).
  Widget _buildUsdaLayout(ThemeData theme, ServingInfo value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('Serving', style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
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
        _buildStepperRow(theme, value),
      ],
    );
  }

  /// Web / recipe without gramsPerServing: stepper + label.
  Widget _buildSimpleLayout(ThemeData theme, ServingInfo value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('Serving', style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
        Row(
          children: [
            ..._stepperChildren(value),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                'servings of what was looked up',
                style: theme.textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// Recipe with gramsPerServing: grouped card with stepper, grams field,
  /// and cup presets.
  Widget _buildRecipeWeightLayout(ThemeData theme, ServingInfo value) {
    final activeCup = _activeCupGrams;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('Serving', style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Stepper + grams field on one row
              Row(
                children: [
                  ..._stepperChildren(value),
                  const Spacer(),
                  SizedBox(
                    width: 88,
                    height: 36,
                    child: TextField(
                      controller: _gramsController,
                      focusNode: _gramsFocus,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(RegExp(r'[\d.]')),
                      ],
                      textAlign: TextAlign.right,
                      style: theme.textTheme.bodyMedium,
                      decoration: InputDecoration(
                        suffixText: 'g',
                        suffixStyle: theme.textTheme.bodySmall,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      textInputAction: TextInputAction.done,
                      onChanged: _onGramsChanged,
                      onSubmitted: (_) {
                        _editing = false;
                        _syncGramsText();
                      },
                    ),
                  ),
                ],
              ),
              // Subtitle
              Padding(
                padding: const EdgeInsets.only(top: 4, left: 4),
                child: Text(
                  '~${_gramsPerServing!.round()} g each',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              // Cup presets
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final preset in _cupPresets)
                    ActionChip(
                      label: Text(preset.label),
                      labelStyle: theme.textTheme.labelMedium,
                      visualDensity: VisualDensity.compact,
                      backgroundColor: activeCup == preset.grams
                          ? theme.colorScheme.primaryContainer
                          : null,
                      side: activeCup == preset.grams
                          ? BorderSide(color: theme.colorScheme.primary)
                          : null,
                      onPressed: () => _onCupTapped(preset.grams),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// The [-] count [+] stepper widgets, shared across layouts.
  List<Widget> _stepperChildren(ServingInfo value) => [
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
            visualDensity: VisualDensity.compact,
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
          child: Text(
            formatCount(value.count),
            style: Theme.of(context).textTheme.titleMedium,
          ),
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
            visualDensity: VisualDensity.compact,
            onPressed: value.canIncrease
                ? () {
                    _editing = false;
                    widget.onChanged(value.increased());
                  }
                : null,
          ),
        ),
      ];

  /// The stepper inside a Row (for layouts that add trailing content).
  Widget _buildStepperRow(ThemeData theme, ServingInfo value) {
    return Row(children: _stepperChildren(value));
  }
}
