import 'dart:async';

import 'package:carb_tracker/models/food_item.dart';
import 'package:carb_tracker/models/serving_info.dart';
import 'package:carb_tracker/screens/recipe_input_screen.dart';
import 'package:carb_tracker/services/recipe_service.dart';
import 'package:carb_tracker/services/scanner_channel.dart';
import 'package:carb_tracker/utils/user_facing_exception.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// ---------------------------------------------------------------------------
// Minimal fake RecipeService
// ---------------------------------------------------------------------------

class _FakeRecipeService implements RecipeService {
  _FakeRecipeService({required this.result});

  final RecipeResult result;

  @override
  Future<RecipeResult> analyzeRecipe(String recipeText) async => result;

  @override
  Future<String?> cleanOcrText(String ocrText) async => null;
}

class _ErrorRecipeService implements RecipeService {
  _ErrorRecipeService({required this.error});

  final Exception error;

  @override
  Future<RecipeResult> analyzeRecipe(String recipeText) async => throw error;

  @override
  Future<String?> cleanOcrText(String ocrText) async => null;
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

RecipeResult _makeResult({
  String name = 'Turkey Chili',
  double amount = 6,
  String unit = 'servings',
  double? gramsPerServing = 350.0,
  double carbs = 32.5,
  double? protein = 28.0,
  double? fat = 12.3,
  double? fiber = 8.1,
  double? calories = 350.0,
  List<RecipeIngredient>? ingredients,
}) =>
    RecipeResult(
      name: name,
      totalYield: RecipeYield(
        amount: amount,
        unit: unit,
        gramsPerServing: gramsPerServing,
      ),
      perServing: Nutrients(
        carbs: carbs,
        protein: protein,
        fat: fat,
        fiber: fiber,
        calories: calories,
      ),
      ingredients: ingredients ??
          [
            const RecipeIngredient(name: 'Ground turkey', carbs: 0),
            const RecipeIngredient(name: 'Kidney beans', carbs: 20),
          ],
      citations: const [],
      quota: null,
    );

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

void main() {
  group('RecipeInputScreen — input state', () {
    testWidgets('renders text field and Analyze button', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: RecipeInputScreen()),
      );
      expect(find.byKey(const Key('recipeTextField')), findsOneWidget);
      expect(find.byKey(const Key('analyzeButton')), findsOneWidget);
    });

    testWidgets('Analyze button is disabled when text is empty', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: RecipeInputScreen()),
      );
      final button = tester.widget<ElevatedButton>(
        find.byKey(const Key('analyzeButton')),
      );
      expect(button.onPressed, isNull);
    });

    testWidgets('Analyze button is enabled when text is non-empty', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: RecipeInputScreen()),
      );
      await tester.enterText(
          find.byKey(const Key('recipeTextField')), 'chicken breast recipe');
      await tester.pumpAndSettle();
      final button = tester.widget<ElevatedButton>(
        find.byKey(const Key('analyzeButton')),
      );
      expect(button.onPressed, isNotNull);
    });

    testWidgets('pre-fills text from initialText parameter', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: RecipeInputScreen(initialText: 'Pasta Carbonara recipe'),
        ),
      );
      expect(find.text('Pasta Carbonara recipe'), findsOneWidget);
    });

    testWidgets('shows hint text', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: RecipeInputScreen()),
      );
      expect(find.text('Paste your recipe here...'), findsOneWidget);
    });
  });

  group('RecipeInputScreen — loading state', () {
    testWidgets('shows loading indicator while analyzing', (tester) async {
      // Completer so we can hold the future open.
      final completer = Completer<RecipeResult>();

      final service = _CompletableService(completer: completer);
      await tester.pumpWidget(
        MaterialApp(home: RecipeInputScreen(recipeService: service)),
      );

      await tester.enterText(
          find.byKey(const Key('recipeTextField')), 'chicken breast recipe');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('analyzeButton')));
      // One pump to process the setState(loading) but not await the future.
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Analyzing recipe...'), findsOneWidget);

      // Complete so the widget cleans up properly.
      completer.complete(_makeResult());
      await tester.pumpAndSettle();
    });
  });

  group('RecipeInputScreen — result state', () {
    testWidgets('shows recipe name, yield, and Log button', (tester) async {
      final service = _FakeRecipeService(result: _makeResult());
      await tester.pumpWidget(
        MaterialApp(home: RecipeInputScreen(recipeService: service)),
      );

      await tester.enterText(
          find.byKey(const Key('recipeTextField')), 'chicken breast recipe');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('analyzeButton')));
      await tester.pumpAndSettle();

      expect(find.text('Turkey Chili'), findsOneWidget);
      expect(find.text('Makes 6 servings'), findsOneWidget);
      expect(find.byKey(const Key('logButton')), findsOneWidget);
    });

    testWidgets('shows per-serving carbs', (tester) async {
      final service = _FakeRecipeService(result: _makeResult(carbs: 32.5));
      await tester.pumpWidget(
        MaterialApp(home: RecipeInputScreen(recipeService: service)),
      );

      await tester.enterText(
          find.byKey(const Key('recipeTextField')), 'some recipe');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('analyzeButton')));
      await tester.pumpAndSettle();

      expect(find.text('32.5'), findsOneWidget);
      expect(find.text('g carbs'), findsOneWidget);
    });

    testWidgets('shows ServingPicker', (tester) async {
      final service = _FakeRecipeService(result: _makeResult());
      await tester.pumpWidget(
        MaterialApp(home: RecipeInputScreen(recipeService: service)),
      );

      await tester.enterText(
          find.byKey(const Key('recipeTextField')), 'some recipe');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('analyzeButton')));
      await tester.pumpAndSettle();

      expect(find.text('Serving'), findsOneWidget);
    });

    testWidgets('tapping Log pops with a FoodItem', (tester) async {
      final service = _FakeRecipeService(result: _makeResult());
      FoodItem? poppedItem;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                final result = await Navigator.of(context).push<FoodItem?>(
                  MaterialPageRoute(
                    builder: (_) => RecipeInputScreen(recipeService: service),
                  ),
                );
                poppedItem = result;
              },
              child: const Text('Open'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.enterText(
          find.byKey(const Key('recipeTextField')), 'some recipe');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('analyzeButton')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('logButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('logButton')));
      await tester.pumpAndSettle();

      expect(poppedItem, isNotNull);
      expect(poppedItem!.name, 'Turkey Chili');
      expect(poppedItem!.carbs, 32.5);
      expect(poppedItem!.serving?.isRecipe, isTrue);
    });

    testWidgets('Log with 2 servings doubles carbs', (tester) async {
      final service = _FakeRecipeService(result: _makeResult(carbs: 30.0));
      FoodItem? poppedItem;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                final result = await Navigator.of(context).push<FoodItem?>(
                  MaterialPageRoute(
                    builder: (_) => RecipeInputScreen(recipeService: service),
                  ),
                );
                poppedItem = result;
              },
              child: const Text('Open'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.enterText(
          find.byKey(const Key('recipeTextField')), 'some recipe');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('analyzeButton')));
      await tester.pumpAndSettle();

      // Tap "More servings" once to get 1.5 servings.
      await tester.tap(find.bySemanticsLabel('More servings'));
      await tester.pump();
      // Tap again to get 2 servings.
      await tester.tap(find.bySemanticsLabel('More servings'));
      await tester.pump();

      await tester.ensureVisible(find.byKey(const Key('logButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('logButton')));
      await tester.pumpAndSettle();

      expect(poppedItem, isNotNull);
      expect(poppedItem!.carbs, closeTo(60.0, 0.1));
    });

    testWidgets('Close button pops with null', (tester) async {
      final service = _FakeRecipeService(result: _makeResult());
      FoodItem? poppedItem;
      var popped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                final result = await Navigator.of(context).push<FoodItem?>(
                  MaterialPageRoute(
                    builder: (_) => RecipeInputScreen(recipeService: service),
                  ),
                );
                popped = true;
                poppedItem = result;
              },
              child: const Text('Open'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      expect(popped, isTrue);
      expect(poppedItem, isNull);
    });
  });

  group('RecipeInputScreen — error handling', () {
    testWidgets('UserFacingException shows snackbar and returns to input',
        (tester) async {
      final service = _ErrorRecipeService(
        error: const UserFacingException('Quota exceeded'),
      );
      await tester.pumpWidget(
        MaterialApp(home: RecipeInputScreen(recipeService: service)),
      );

      await tester.enterText(
          find.byKey(const Key('recipeTextField')), 'some recipe');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('analyzeButton')));
      await tester.pumpAndSettle();

      expect(find.text('Quota exceeded'), findsOneWidget);
      // Back to input state.
      expect(find.byKey(const Key('recipeTextField')), findsOneWidget);
      expect(find.byKey(const Key('analyzeButton')), findsOneWidget);
    });

    testWidgets('generic exception shows fallback snackbar', (tester) async {
      final service = _ErrorRecipeService(
        error: Exception('internal error'),
      );
      await tester.pumpWidget(
        MaterialApp(home: RecipeInputScreen(recipeService: service)),
      );

      await tester.enterText(
          find.byKey(const Key('recipeTextField')), 'some recipe');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('analyzeButton')));
      await tester.pumpAndSettle();

      expect(find.text('Something went wrong. Please try again.'), findsOneWidget);
      expect(find.byKey(const Key('recipeTextField')), findsOneWidget);
    });
  });

  group('RecipeInputScreen — ingredients', () {
    testWidgets('ingredient list is collapsible', (tester) async {
      final service = _FakeRecipeService(result: _makeResult());
      await tester.pumpWidget(
        MaterialApp(home: RecipeInputScreen(recipeService: service)),
      );

      await tester.enterText(
          find.byKey(const Key('recipeTextField')), 'some recipe');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('analyzeButton')));
      await tester.pumpAndSettle();

      // Ingredients are collapsed by default.
      expect(find.text('Ground turkey'), findsNothing);

      // Expand it — scroll into view first; the card
      // sits below the fold in the result scroll view.
      await tester.ensureVisible(
        find.text('Ingredients (2)'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ingredients (2)'));
      await tester.pumpAndSettle();

      expect(find.text('Ground turkey'), findsOneWidget);
      expect(find.text('Kidney beans'), findsOneWidget);
    });
  });

  group('RecipeInputScreen — scan button', () {
    testWidgets('scan button is visible in input phase', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: RecipeInputScreen(scanDocument: () async => null),
        ),
      );
      expect(find.byKey(const Key('scanButton')), findsOneWidget);
    });

    testWidgets('scan fills the text field', (tester) async {
      final service = _FakeRecipeService(result: _makeResult());
      await tester.pumpWidget(
        MaterialApp(
          home: RecipeInputScreen(
            recipeService: service,
            scanDocument: () async => '1 cup flour\n2 eggs',
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('scanButton')));
      await tester.pumpAndSettle();

      final field = tester.widget<TextField>(
        find.byKey(const Key('recipeTextField')),
      );
      expect(field.controller!.text, '1 cup flour\n2 eggs');
    });

    testWidgets('scan returning null does not change the text field',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: RecipeInputScreen(
            initialText: 'existing recipe',
            scanDocument: () async => null,
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('scanButton')));
      await tester.pumpAndSettle();

      final field = tester.widget<TextField>(
        find.byKey(const Key('recipeTextField')),
      );
      expect(field.controller!.text, 'existing recipe');
    });

    testWidgets('scan returning empty string does not change the text field',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: RecipeInputScreen(
            initialText: 'existing recipe',
            scanDocument: () async => '   ',
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('scanButton')));
      await tester.pumpAndSettle();

      final field = tester.widget<TextField>(
        find.byKey(const Key('recipeTextField')),
      );
      expect(field.controller!.text, 'existing recipe');
    });

    testWidgets('scan when field has text shows confirmation dialog',
        (tester) async {
      final service = _FakeRecipeService(result: _makeResult());
      await tester.pumpWidget(
        MaterialApp(
          home: RecipeInputScreen(
            recipeService: service,
            initialText: 'old recipe',
            scanDocument: () async => 'new scanned recipe',
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('scanButton')));
      await tester.pumpAndSettle();

      // Dialog should be showing.
      expect(find.text('Replace recipe text?'), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);
      expect(find.text('Replace'), findsOneWidget);

      // Tap Replace.
      await tester.tap(find.text('Replace'));
      await tester.pumpAndSettle();

      final field = tester.widget<TextField>(
        find.byKey(const Key('recipeTextField')),
      );
      expect(field.controller!.text, 'new scanned recipe');
    });

    testWidgets('scan cancel on confirmation keeps original text',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: RecipeInputScreen(
            initialText: 'old recipe',
            scanDocument: () async => 'new scanned recipe',
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('scanButton')));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      final field = tester.widget<TextField>(
        find.byKey(const Key('recipeTextField')),
      );
      expect(field.controller!.text, 'old recipe');
    });
  });

  group('RecipeInputScreen — scan errors', () {
    testWidgets('scan error shows snackbar with error message',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: RecipeInputScreen(
            scanDocument: () async =>
                throw const ScannerException('Camera failed'),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('scanButton')));
      await tester.pumpAndSettle();

      expect(find.text('Camera failed'), findsOneWidget);
      // Still on input phase.
      expect(find.byKey(const Key('recipeTextField')), findsOneWidget);
    });

    testWidgets('scan shows loading indicator while future is pending',
        (tester) async {
      final completer = Completer<String?>();
      await tester.pumpWidget(
        MaterialApp(
          home: RecipeInputScreen(
            scanDocument: () => completer.future,
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('scanButton')));
      await tester.pump();

      // Scan button should show a loading indicator.
      expect(
        find.descendant(
          of: find.byKey(const Key('scanButton')),
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );

      // Complete so the widget cleans up.
      completer.complete(null);
      await tester.pumpAndSettle();
    });
  });

  group('RecipeInputScreen — save button', () {
    testWidgets('save button is visible in result phase', (tester) async {
      final service = _FakeRecipeService(result: _makeResult());
      await tester.pumpWidget(
        MaterialApp(home: RecipeInputScreen(recipeService: service)),
      );

      await tester.enterText(
          find.byKey(const Key('recipeTextField')), 'some recipe');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('analyzeButton')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('saveButton')), findsOneWidget);
    });

    testWidgets('save button is not visible in input phase', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: RecipeInputScreen()),
      );
      expect(find.byKey(const Key('saveButton')), findsNothing);
    });

    testWidgets('tapping save shows bottom sheet with three options',
        (tester) async {
      final service = _FakeRecipeService(result: _makeResult());
      await tester.pumpWidget(
        MaterialApp(home: RecipeInputScreen(recipeService: service)),
      );

      await tester.enterText(
          find.byKey(const Key('recipeTextField')), 'some recipe');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('analyzeButton')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('saveButton')));
      await tester.pumpAndSettle();

      expect(find.text('Recipe & Nutrition'), findsOneWidget);
      expect(find.text('Recipe Only'), findsOneWidget);
      expect(find.text('Nutrition Only'), findsOneWidget);
    });

    testWidgets('tapping Recipe & Nutrition shares formatted text',
        (tester) async {
      final service = _FakeRecipeService(result: _makeResult());
      String? sharedText;

      await tester.pumpWidget(
        MaterialApp(
          home: RecipeInputScreen(
            recipeService: service,
            shareText: (text) async => sharedText = text,
          ),
        ),
      );

      await tester.enterText(
          find.byKey(const Key('recipeTextField')), 'some recipe');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('analyzeButton')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('saveButton')));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Recipe & Nutrition'));
      await tester.pumpAndSettle();

      expect(sharedText, isNotNull);
      expect(sharedText, contains('Turkey Chili'));
      expect(sharedText, contains('some recipe'));
      expect(sharedText, contains('Carbs: 32.5g'));
      expect(sharedText, contains('Analyzed by CarpeCarb'));
    });

    testWidgets('tapping Recipe Only shares just the recipe', (tester) async {
      final service = _FakeRecipeService(result: _makeResult());
      String? sharedText;

      await tester.pumpWidget(
        MaterialApp(
          home: RecipeInputScreen(
            recipeService: service,
            shareText: (text) async => sharedText = text,
          ),
        ),
      );

      await tester.enterText(
          find.byKey(const Key('recipeTextField')), 'some recipe');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('analyzeButton')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('saveButton')));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Recipe Only'));
      await tester.pumpAndSettle();

      expect(sharedText, isNotNull);
      expect(sharedText, contains('Turkey Chili'));
      expect(sharedText, contains('some recipe'));
      expect(sharedText, isNot(contains('Carbs:')));
    });

    testWidgets('tapping Nutrition Only shares just nutrition', (tester) async {
      final service = _FakeRecipeService(result: _makeResult());
      String? sharedText;

      await tester.pumpWidget(
        MaterialApp(
          home: RecipeInputScreen(
            recipeService: service,
            shareText: (text) async => sharedText = text,
          ),
        ),
      );

      await tester.enterText(
          find.byKey(const Key('recipeTextField')), 'some recipe');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('analyzeButton')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('saveButton')));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Nutrition Only'));
      await tester.pumpAndSettle();

      expect(sharedText, isNotNull);
      expect(sharedText, contains('Turkey Chili'));
      expect(sharedText, contains('Carbs: 32.5g'));
      expect(sharedText, isNot(contains('some recipe')));
    });
  });

  group('RecipeInputScreen — yield editing', () {
    Future<void> pumpToResult(WidgetTester tester, {
      double carbs = 439.0,
      double amount = 1,
    }) async {
      final service = _FakeRecipeService(
        result: _makeResult(
          name: 'Chocolate Chip Cookies',
          carbs: carbs,
          amount: amount,
          unit: 'servings',
          gramsPerServing: null,
          protein: null,
          fat: null,
          fiber: null,
          calories: null,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: RecipeInputScreen(recipeService: service),
        ),
      );
      await tester.enterText(
        find.byKey(const Key('recipeTextField')),
        'cookie recipe',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('analyzeButton')));
      await tester.pumpAndSettle();
    }

    testWidgets(
      'tapping yield subtitle opens edit dialog',
      (tester) async {
        await pumpToResult(tester);
        expect(find.text('Makes 1 servings'), findsOneWidget);
        expect(find.byIcon(Icons.edit), findsOneWidget);

        await tester.tap(find.byIcon(Icons.edit));
        await tester.pumpAndSettle();

        expect(find.text('Adjust yield'), findsOneWidget);
        expect(find.text('How many servings?'), findsOneWidget);
      },
    );

    testWidgets(
      'entering new yield updates carbs',
      (tester) async {
        await pumpToResult(tester);
        expect(find.text('439.0'), findsOneWidget);

        await tester.tap(find.byIcon(Icons.edit));
        await tester.pumpAndSettle();

        // Clear the pre-filled "1" and enter 36.
        await tester.enterText(
          find.byKey(const Key('yieldField')),
          '36',
        );
        await tester.tap(find.text('Update'));
        await tester.pumpAndSettle();

        // 439 / 36 = 12.194... → round1 = 12.2
        expect(find.text('12.2'), findsOneWidget);
        expect(find.text('Makes 36 servings'), findsOneWidget);
      },
    );

    testWidgets(
      'invalid yield shows error',
      (tester) async {
        await pumpToResult(tester);

        await tester.tap(find.byIcon(Icons.edit));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('yieldField')),
          '0',
        );
        await tester.tap(find.text('Update'));
        await tester.pumpAndSettle();

        expect(
          find.text('Enter a number > 0'),
          findsOneWidget,
        );
        // Dialog stays open.
        expect(find.text('Adjust yield'), findsOneWidget);
      },
    );

    testWidgets(
      'cancel preserves original values',
      (tester) async {
        await pumpToResult(tester);

        await tester.tap(find.byIcon(Icons.edit));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        expect(find.text('439.0'), findsOneWidget);
        expect(find.text('Makes 1 servings'), findsOneWidget);
      },
    );
  });
}

// ---------------------------------------------------------------------------
// Utility: service that holds until a completer resolves
// ---------------------------------------------------------------------------

class _CompletableService implements RecipeService {
  _CompletableService({required this.completer});

  final Completer<RecipeResult> completer;

  @override
  Future<RecipeResult> analyzeRecipe(String recipeText) => completer.future;

  @override
  Future<String?> cleanOcrText(String ocrText) async => null;
}
