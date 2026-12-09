import 'dart:math';

import 'package:flutter/material.dart';

import '../utils/a11y_labels.dart';
import '../utils/lookup_progress.dart';

/// Foods with amounts, to show a new user what to type.
const List<String> examplePrompts = [
  '2 slices pepperoni pizza',
  'Chipotle chicken burrito bowl',
  '1 cup cooked white rice',
  'Grande oat milk latte',
];

/// Rotating tips shown below the example prompts. A random one is picked each
/// time the widget is built (i.e. each app open / hot restart).
const List<String> tips = [
  // Accuracy
  "Tip: 'homemade' vs 'restaurant' can change the count",
  "Tip: 'grilled chicken thigh' beats just 'chicken'",
  "Tip: brand names help — 'Chobani yogurt' vs 'yogurt'",
  "Tip: cooking method matters — fried, baked, and boiled aren't equal",
  // Awareness
  "Sauces and dressings add up — don't forget them",
  "Drinks have carbs too — check your coffee order",
  "Condiments count — ketchup, BBQ sauce, honey",
  "Don't forget the bun, tortilla, or wrap",
  // Usage
  "Search meals or individual ingredients — both work",
  "Not sure of the amount? A rough guess still helps",
  "Tip: check the sides too — fries, rice, bread",
  // Surprising carb facts
  "Did you know? A banana has ~27g of carbs",
  "Surprise: sushi rice packs more carbs than you'd think",
  "Plot twist: 'sugar-free' doesn't always mean low-carb",
];

/// The empty Today list for someone with nothing logged or saved yet. Teaches
/// that the amount is what makes a lookup accurate. A tap only fills the food
/// field, so nothing is looked up (or counted against the free quota) until
/// the user taps Add.
class ExamplePrompts extends StatefulWidget {
  const ExamplePrompts({super.key, required this.onPick});

  final ValueChanged<String> onPick;

  @override
  State<ExamplePrompts> createState() => _ExamplePromptsState();
}

class _ExamplePromptsState extends State<ExamplePrompts> {
  late final String _tip = tips[Random().nextInt(tips.length)];

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Column(
        children: [
          Semantics(
            header: true,
            child: Text(
              'Try something like:',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: colorScheme.onSurface,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              for (final example in examplePrompts)
                Semantics(
                  button: true,
                  label: exampleChipLabel(example),
                  onTap: () => widget.onPick(example),
                  excludeSemantics: true,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Material(
                      color: colorScheme.surfaceContainerHighest,
                      shape: const StadiumBorder(),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => widget.onPick(example),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 12),
                          child: Text(
                            example,
                            style: TextStyle(
                                fontSize: 14, color: colorScheme.onSurface),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            _tip,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: lookupStatusColor(dark: dark)),
          ),
        ],
      ),
    );
  }
}
