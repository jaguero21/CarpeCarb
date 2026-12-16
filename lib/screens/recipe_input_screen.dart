import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:flutter/material.dart';

import '../config/app_colors.dart';
import '../models/food_item.dart';
import '../models/serving_info.dart';
import '../services/premium_service.dart';
import '../services/recipe_service.dart';
import '../services/scanner_channel.dart';
import '../services/share_channel.dart';
import '../utils/input_validation.dart';
import '../utils/recipe_formatter.dart';
import '../utils/scan_text_formatter.dart';
import '../utils/user_facing_exception.dart';
import '../widgets/serving_picker.dart';

/// Three display states for [RecipeInputScreen].
enum _RecipeScreenState { input, loading, result }

/// A screen where the user pastes a recipe, taps Analyze, sees the nutritional
/// result, and optionally logs it.  Pops with a [FoodItem] when the user taps
/// Log; pops with null when they dismiss without logging.
class RecipeInputScreen extends StatefulWidget {
  const RecipeInputScreen({
    super.key,
    this.initialText,
    this.recipeService,
    this.premiumService,
    this.scanDocument,
    this.shareText,
  });

  /// Pre-filled text for the recipe field (e.g. from the share extension).
  final String? initialText;

  /// Overridable for testing.
  final RecipeService? recipeService;

  /// Overridable for testing.
  final PremiumService? premiumService;

  /// Scanner function — overridable for testing.
  final Future<String?> Function()? scanDocument;

  /// Share function — overridable for testing.
  final Future<void> Function(String text)? shareText;

  @override
  State<RecipeInputScreen> createState() => _RecipeInputScreenState();
}

class _RecipeInputScreenState extends State<RecipeInputScreen> {
  _RecipeScreenState _phase = _RecipeScreenState.input;
  bool _isScanning = false;

  late final TextEditingController _controller;
  final FocusNode _focusNode = FocusNode();

  String? _inputError;
  RecipeResult? _result;
  ServingInfo? _serving;

  // Originals for yield recomputation (avoid rounding drift).
  Nutrients? _originalBase;
  double? _originalYield;
  double? _originalGps;

  RecipeService get _service => widget.recipeService ?? RecipeService();
  Future<String?> Function() get _scan =>
      widget.scanDocument ?? ScannerChannel.scanDocument;
  Future<void> Function(String) get _share =>
      widget.shareText ?? ShareChannel.share;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialText ?? '');
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  bool get _canAnalyze =>
      _phase == _RecipeScreenState.input &&
      _controller.text.trim().isNotEmpty;

  /// Show the scan button if explicitly provided or if running on iOS.
  bool get _showScanButton =>
      widget.scanDocument != null ||
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS);

  String _yieldSubtitle(RecipeResult r) {
    final amount = r.totalYield.amount;
    final unit = r.totalYield.unit;
    final amountStr = amount == amount.roundToDouble()
        ? amount.toInt().toString()
        : amount.toString();
    return 'Makes $amountStr $unit';
  }

  Future<void> _editYield() async {
    final controller = TextEditingController(
      text: _result!.totalYield.amount.toInt().toString(),
    );
    final newAmount = await showDialog<double>(
      context: context,
      builder: (ctx) {
        String? error;
        return StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: const Text('Adjust yield'),
            content: TextField(
              controller: controller,
              keyboardType:
                  const TextInputType.numberWithOptions(
                decimal: true,
              ),
              key: const Key('yieldField'),
              autofocus: true,
              decoration: InputDecoration(
                labelText: 'How many servings?',
                errorText: error,
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () {
                  final v = double.tryParse(
                    controller.text.trim(),
                  );
                  if (v == null || v <= 0) {
                    setDialogState(
                      () => error = 'Enter a number > 0',
                    );
                    return;
                  }
                  Navigator.pop(ctx, v);
                },
                child: const Text('Update'),
              ),
            ],
          ),
        );
      },
    );
    if (newAmount == null || !mounted) return;

    final factor = _originalYield! / newAmount;
    final newBase = _originalBase!.scaled(factor);
    final result = _result!;
    final scaledGps =
        _originalGps != null ? _originalGps! * factor : null;
    setState(() {
      _result = RecipeResult(
        name: result.name,
        totalYield: result.totalYield.copyWith(
          amount: newAmount,
          gramsPerServing: scaledGps,
        ),
        perServing: newBase,
        ingredients: result.ingredients,
        citations: result.citations,
        quota: result.quota,
      );
      _serving = ServingInfo.recipe(
        base: newBase,
        gramsPerServing: scaledGps,
      );
    });
  }

  // ---------------------------------------------------------------------------
  // Actions
  // ---------------------------------------------------------------------------

  Future<void> _analyze() async {
    final text = _controller.text;
    final error = InputValidation.validateRecipeInput(text);
    if (error != null) {
      setState(() => _inputError = error);
      return;
    }

    setState(() {
      _inputError = null;
      _phase = _RecipeScreenState.loading;
    });
    FocusManager.instance.primaryFocus?.unfocus();

    try {
      final result = await _service.analyzeRecipe(text);
      if (!mounted) return;
      final serving = ServingInfo.recipe(
        base: result.perServing,
        gramsPerServing: result.totalYield.gramsPerServing,
      );
      setState(() {
        _result = result;
        _serving = serving;
        _originalBase = result.perServing;
        _originalYield = result.totalYield.amount;
        _originalGps = result.totalYield.gramsPerServing;
        _phase = _RecipeScreenState.result;
      });
      // Apply server quota if available.
      if (result.quota != null && widget.premiumService != null) {
        await widget.premiumService!.applyServerQuota(result.quota!);
      }
    } on UserFacingException catch (e) {
      if (!mounted) return;
      setState(() => _phase = _RecipeScreenState.input);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message),
          duration: const Duration(seconds: 4),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _phase = _RecipeScreenState.input);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Something went wrong. Please try again.'),
          duration: Duration(seconds: 4),
        ),
      );
    }
  }

  void _log() {
    final result = _result;
    final serving = _serving;
    if (result == null || serving == null) return;

    final base = result.toFoodItem();
    final logged = base.withServing(serving, now: DateTime.now());
    Navigator.of(context).pop(logged);
  }

  void _reset() {
    setState(() {
      _phase = _RecipeScreenState.input;
      _result = null;
      _serving = null;
      _inputError = null;
    });
  }

  Future<void> _scanRecipe() async {
    setState(() => _isScanning = true);
    final String? scanned;
    try {
      scanned = await _scan();
    } on ScannerException catch (e) {
      if (!mounted) return;
      setState(() => _isScanning = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message),
          duration: const Duration(seconds: 4),
        ),
      );
      return;
    } finally {
      if (mounted && _isScanning) {
        setState(() => _isScanning = false);
      }
    }
    if (!mounted || scanned == null || scanned.trim().isEmpty) return;

    if (_controller.text.trim().isNotEmpty) {
      final replace = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Replace recipe text?'),
          content: const Text(
              'The recipe field already has text. Replace it with the scanned text?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Replace'),
            ),
          ],
        ),
      );
      if (replace != true) return;
    }

    final formatted = ScanTextFormatter.format(scanned);

    // Show regex-cleaned text immediately so the user sees progress.
    _controller.text = formatted;
    _controller.selection =
        TextSelection.collapsed(offset: formatted.length);
    setState(() => _inputError = null);

    // AI cleanup in the background — replaces the text when done.
    // Skip if the user already started editing.
    final cleaned = await _service.cleanOcrText(formatted);
    if (!mounted) return;
    if (cleaned != null &&
        cleaned.trim().isNotEmpty &&
        _controller.text == formatted) {
      _focusNode.unfocus();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (!mounted) return;
      _controller.text = cleaned;
      _controller.selection =
          TextSelection.collapsed(offset: cleaned.length);
    }
  }

  void _saveRecipe() {
    final result = _result;
    if (result == null) return;

    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text(
                'Save to...',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.select_all),
              title: const Text('Recipe & Nutrition'),
              subtitle: const Text('Full recipe with nutrition breakdown'),
              onTap: () {
                Navigator.of(ctx).pop();
                _share(RecipeFormatter.formatRecipeAndNutrition(
                    _controller.text, result));
              },
            ),
            ListTile(
              leading: const Icon(Icons.article_outlined),
              title: const Text('Recipe Only'),
              subtitle: const Text('Just the recipe text'),
              onTap: () {
                Navigator.of(ctx).pop();
                _share(RecipeFormatter.formatRecipeOnly(
                    _controller.text, result));
              },
            ),
            ListTile(
              leading: const Icon(Icons.bar_chart),
              title: const Text('Nutrition Only'),
              subtitle: const Text('Just the nutrition breakdown'),
              onTap: () {
                Navigator.of(ctx).pop();
                _share(RecipeFormatter.formatNutritionOnly(result));
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Recipe Analysis'),
        leading: IconButton(
          icon: const Icon(Icons.close),
          tooltip: 'Close',
          onPressed: () => Navigator.of(context).pop(null),
        ),
        actions: [
          if (_phase == _RecipeScreenState.result) ...[
            IconButton(
              key: const Key('saveButton'),
              icon: const Icon(Icons.ios_share),
              tooltip: 'Save recipe',
              onPressed: _saveRecipe,
            ),
            TextButton(
              onPressed: _reset,
              child: const Text('New Recipe'),
            ),
          ],
        ],
      ),
      body: SafeArea(
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          child: switch (_phase) {
            _RecipeScreenState.input => _buildInputPhase(isDark),
            _RecipeScreenState.loading => _buildLoadingPhase(),
            _RecipeScreenState.result => _buildResultPhase(isDark),
          },
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Input phase
  // ---------------------------------------------------------------------------

  Widget _buildInputPhase(bool isDark) {
    return GestureDetector(
      key: const ValueKey('input'),
      behavior: HitTestBehavior.translucent,
      onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
      child: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    'Paste your recipe below and tap Analyze to get a per-serving nutrition estimate.',
                    style: TextStyle(
                      fontSize: 14,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      height: 1.5,
                    ),
                  ),
                ),
                if (_showScanButton) ...[
                  const SizedBox(width: 8),
                  IconButton(
                    key: const Key('scanButton'),
                    icon: _isScanning
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                            ),
                          )
                        : const Icon(Icons.document_scanner_outlined),
                    tooltip: 'Scan recipe',
                    onPressed: _isScanning ? null : _scanRecipe,
                    style: IconButton.styleFrom(
                      backgroundColor: Theme.of(context)
                          .colorScheme
                          .primaryContainer,
                      foregroundColor: Theme.of(context)
                          .colorScheme
                          .onPrimaryContainer,
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 16),
            TextField(
              key: const Key('recipeTextField'),
              controller: _controller,
              focusNode: _focusNode,
              maxLines: null,
              maxLength: 5000,
              textInputAction: TextInputAction.newline,
              decoration: InputDecoration(
                hintText: 'Paste your recipe here...',
                errorText: _inputError,
                alignLabelWithHint: true,
                contentPadding: const EdgeInsets.all(16),
              ),
              onChanged: (_) {
                // Rebuild so Analyze button's enabled state stays current.
                setState(() {
                  if (_inputError != null) _inputError = null;
                });
              },
            ),
            const SizedBox(height: 16),
            _buildAnalyzeButton(isDark),
          ],
        ),
      ),
    );
  }

  Widget _buildAnalyzeButton(bool isDark) {
    return Container(
      decoration: BoxDecoration(
        gradient: _canAnalyze ? AppColors.primaryGradient : null,
        color: _canAnalyze
            ? null
            : Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(16),
        boxShadow: _canAnalyze
            ? [
                BoxShadow(
                  color: AppColors.sage.withValues(alpha: 0.2),
                  blurRadius: 15,
                  offset: const Offset(0, 4),
                ),
              ]
            : null,
      ),
      child: ElevatedButton(
        key: const Key('analyzeButton'),
        onPressed: _canAnalyze ? _analyze : null,
        style: ElevatedButton.styleFrom(
          backgroundColor: Colors.transparent,
          shadowColor: Colors.transparent,
          disabledBackgroundColor: Colors.transparent,
          padding: const EdgeInsets.symmetric(vertical: 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.auto_awesome,
              size: 20,
              color: _canAnalyze
                  ? Colors.white
                  : Theme.of(context)
                      .colorScheme
                      .onSurface
                      .withValues(alpha: 0.38),
            ),
            const SizedBox(width: 8),
            Text(
              'Analyze Recipe',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w500,
                color: _canAnalyze
                    ? Colors.white
                    : Theme.of(context)
                        .colorScheme
                        .onSurface
                        .withValues(alpha: 0.38),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Loading phase
  // ---------------------------------------------------------------------------

  Widget _buildLoadingPhase() {
    return const Center(
      key: ValueKey('loading'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircularProgressIndicator(color: AppColors.sage),
          SizedBox(height: 20),
          Text(
            'Analyzing recipe...',
            style: TextStyle(fontSize: 16),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Result phase
  // ---------------------------------------------------------------------------

  Widget _buildResultPhase(bool isDark) {
    final result = _result!;
    final serving = _serving!;

    return SingleChildScrollView(
      key: const ValueKey('result'),
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ── Recipe title + yield ──
          Text(
            result.name,
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          GestureDetector(
            onTap: _editYield,
            child: Row(
              children: [
                Text(
                  _yieldSubtitle(result),
                  style: TextStyle(
                    fontSize: 16,
                    color: Theme.of(context)
                        .colorScheme
                        .onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  Icons.edit,
                  size: 16,
                  color: Theme.of(context)
                      .colorScheme
                      .onSurfaceVariant,
                ),
              ],
            ),
          ),

          const SizedBox(height: 20),

          // ── Per-serving nutrition card ──
          _buildNutritionCard(isDark, result, serving),

          const SizedBox(height: 16),

          // ── Serving picker ──
          Container(
            padding: const EdgeInsets.all(20),
            decoration: _cardDecoration(isDark),
            child: ServingPicker(
              value: serving,
              onChanged: (updated) => setState(() => _serving = updated),
            ),
          ),

          // ── Ingredients ──
          if (result.ingredients.isNotEmpty) ...[
            const SizedBox(height: 16),
            _buildIngredientsCard(isDark, result),
          ],

          const SizedBox(height: 24),

          // ── Log button ──
          _buildLogButton(isDark),
        ],
      ),
    );
  }

  BoxDecoration _cardDecoration(bool isDark) {
    return BoxDecoration(
      color: isDark ? AppColors.darkSurface : Colors.white,
      borderRadius: BorderRadius.circular(20),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: isDark ? 0.3 : 0.08),
          blurRadius: 6,
          offset: const Offset(0, 4),
        ),
      ],
    );
  }

  Widget _buildNutritionCard(
      bool isDark, RecipeResult result, ServingInfo serving) {
    final nutrients = serving.nutrients();

    Widget macroChip(String label, double? value, Color color) {
      if (value == null) return const SizedBox.shrink();
      return Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            children: [
              Text(
                '${value.toStringAsFixed(1)}g',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: _cardDecoration(isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Per Serving',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              letterSpacing: 1.0,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),

          // Carbs — prominent
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                nutrients.carbs.toStringAsFixed(1),
                style: const TextStyle(
                  fontSize: 40,
                  fontWeight: FontWeight.w700,
                  color: AppColors.sageDark,
                ),
              ),
              const SizedBox(width: 4),
              const Text(
                'g carbs',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                  color: AppColors.sageDark,
                ),
              ),
            ],
          ),

          // Other macros row
          if (nutrients.protein != null ||
              nutrients.fat != null ||
              nutrients.fiber != null ||
              nutrients.calories != null) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                if (nutrients.protein != null) ...[
                  macroChip('Protein', nutrients.protein, AppColors.sky),
                  const SizedBox(width: 8),
                ],
                if (nutrients.fat != null) ...[
                  macroChip('Fat', nutrients.fat, AppColors.honey),
                  const SizedBox(width: 8),
                ],
                if (nutrients.fiber != null) ...[
                  macroChip('Fiber', nutrients.fiber, AppColors.sage),
                  const SizedBox(width: 8),
                ],
                if (nutrients.calories != null)
                  macroChip('Cal', nutrients.calories, AppColors.terracotta),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildIngredientsCard(bool isDark, RecipeResult result) {
    return _ExpandableIngredientsCard(isDark: isDark, result: result);
  }

  Widget _buildLogButton(bool isDark) {
    return Container(
      decoration: BoxDecoration(
        gradient: AppColors.primaryGradient,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: AppColors.sage.withValues(alpha: 0.2),
            blurRadius: 15,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ElevatedButton(
        key: const Key('logButton'),
        onPressed: _log,
        style: ElevatedButton.styleFrom(
          backgroundColor: Colors.transparent,
          shadowColor: Colors.transparent,
          padding: const EdgeInsets.symmetric(vertical: 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
        child: const Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.add, size: 20, color: Colors.white),
            SizedBox(width: 8),
            Text(
              'Log This Recipe',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w500,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Expandable ingredients sub-widget
// ---------------------------------------------------------------------------

class _ExpandableIngredientsCard extends StatefulWidget {
  const _ExpandableIngredientsCard({
    required this.isDark,
    required this.result,
  });

  final bool isDark;
  final RecipeResult result;

  @override
  State<_ExpandableIngredientsCard> createState() =>
      _ExpandableIngredientsCardState();
}

class _ExpandableIngredientsCardState
    extends State<_ExpandableIngredientsCard> {
  bool _expanded = false;

  BoxDecoration _cardDecoration() {
    return BoxDecoration(
      color: widget.isDark ? AppColors.darkSurface : Colors.white,
      borderRadius: BorderRadius.circular(20),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: widget.isDark ? 0.3 : 0.08),
          blurRadius: 6,
          offset: const Offset(0, 4),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final ingredients = widget.result.ingredients;

    return Container(
      decoration: _cardDecoration(),
      child: Column(
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.circular(20),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              child: Row(
                children: [
                  Text(
                    'Ingredients (${ingredients.length})',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  Icon(
                    _expanded
                        ? Icons.keyboard_arrow_up
                        : Icons.keyboard_arrow_down,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded) ...[
            const Divider(height: 1),
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.symmetric(vertical: 8),
              itemCount: ingredients.length,
              separatorBuilder: (_, __) => const Divider(
                height: 1,
                indent: 20,
                endIndent: 20,
              ),
              itemBuilder: (context, index) {
                final ing = ingredients[index];
                return Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          ing.name,
                          style: const TextStyle(fontSize: 14),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${ing.carbs.toStringAsFixed(1)}g',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: AppColors.sageDark,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}
