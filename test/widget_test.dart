// ignore_for_file: invalid_use_of_protected_member
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:carb_tracker/main.dart';
import 'package:carb_tracker/models/food_item.dart';
import 'package:carb_tracker/services/lookup_api.dart';

void main() {
  String keyOf(DateTime day) =>
      '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';

  String todayKey() => keyOf(DateTime.now());

  String yesterdayKey() {
    final now = DateTime.now();
    return keyOf(DateTime(now.year, now.month, now.day - 1));
  }

  TestDefaultBinaryMessenger messenger() =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  /// Answers the home_widget plugin's calls, which otherwise never complete
  /// in tests, from an in-memory App Group. Returns it so a test can seed it.
  Map<String, Object?> stubHomeWidget() {
    const channel = MethodChannel('home_widget');
    final appGroup = <String, Object?>{};
    messenger().setMockMethodCallHandler(channel, (call) async {
      final args = (call.arguments as Map?) ?? const {};
      switch (call.method) {
        case 'saveWidgetData':
          appGroup[args['id'] as String] = args['data'];
          return true;
        case 'getWidgetData':
          return appGroup[args['id'] as String] ?? args['defaultValue'];
      }
      return null;
    });
    addTearDown(() => messenger().setMockMethodCallHandler(channel, null));
    return appGroup;
  }

  /// Stands in for `SiriBufferChannel`: hands over the buffer once and
  /// empties it, the way the native side does. Returns the buffer so a test
  /// can put items in it.
  List<Map<String, Object?>> stubSiriBuffer() {
    const channel = MethodChannel('com.carpecarb/siribuffer');
    final buffer = <Map<String, Object?>>[];
    messenger().setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'takeLoggedItems') return null;
      if (buffer.isEmpty) return null;
      final taken = jsonEncode(buffer);
      buffer.clear();
      return taken;
    });
    addTearDown(() => messenger().setMockMethodCallHandler(channel, null));
    return buffer;
  }

  /// Makes iCloud pulls return an empty payload, so a resume runs
  /// `_applyCloudData` (and its `_loadSavedData`) alongside the resume's own.
  void stubCloudSync() {
    const channel = MethodChannel('com.carpecarb/cloudsync');
    messenger().setMockMethodCallHandler(channel,
        (call) async => call.method == 'pullFromCloud' ? <String, Object?>{} : null);
    addTearDown(() => messenger().setMockMethodCallHandler(channel, null));
  }

  // Setup SharedPreferences mock before tests.
  // onboarding_complete skips the onboarding dialog
  // whose Scaffold would duplicate snackbars.
  setUp(() {
    SharedPreferences.setMockInitialValues({
      'onboarding_complete': true,
    });
  });

  group('Carb Tracker Total Calculation Tests', () {
    testWidgets('Initial total should be 0.0', (WidgetTester tester) async {
      await tester.pumpWidget(const CarbTrackerApp());
      await tester.pumpAndSettle();

      final state = tester.state<CarbTrackerHomeState>(
        find.byType(CarbTrackerHome),
      );
      expect(state.totalCarbs, 0.0);
      expect(state.foodItems, isEmpty);
    });

    testWidgets('Total updates when adding items manually',
        (WidgetTester tester) async {
      await tester.pumpWidget(const CarbTrackerApp());
      await tester.pumpAndSettle();

      // Get the state to manually add items (simulating successful API calls)
      final state = tester.state<CarbTrackerHomeState>(
        find.byType(CarbTrackerHome),
      );

      // Manually add food items to simulate API responses
      state.setState(() {
        state.foodItems.add(FoodItem(name: 'Apple', carbs: 25.0));
        state.showingDailyTotal = true;
      });
      await tester.pumpAndSettle();

      expect(state.totalCarbs, 25.0);

      // Add a second item to a list that already has a row
      state.setState(() {
        state.foodItems.add(FoodItem(name: 'Banana', carbs: 27.0));
        state.showingDailyTotal = true;
      });
      await tester.pumpAndSettle();

      expect(state.totalCarbs, 52.0);
      // The list has grown by one, so check the state it is built from
      expect(state.foodItems.any((item) => item.name == 'Banana'), isTrue);
    });

    testWidgets('Total updates when removing items',
        (WidgetTester tester) async {
      await tester.pumpWidget(const CarbTrackerApp());
      await tester.pumpAndSettle();

      final state = tester.state<CarbTrackerHomeState>(
        find.byType(CarbTrackerHome),
      );

      // Add multiple items
      state.setState(() {
        state.foodItems.add(FoodItem(name: 'Apple', carbs: 25.0));
        state.foodItems.add(FoodItem(name: 'Banana', carbs: 27.0));
        state.foodItems.add(FoodItem(name: 'Orange', carbs: 15.0));
        state.showingDailyTotal = true;
      });
      await tester.pumpAndSettle();

      expect(state.totalCarbs, 67.0);

      // Remove second item (Banana - 27g)
      state.removeItem(1);
      await tester.pumpAndSettle();

      // Total should be 40.0g (67 - 27)
      expect(state.totalCarbs, 40.0);
      expect(state.foodItems.any((item) => item.name == 'Banana'), isFalse);

      // Remove first item (Apple - 25g)
      state.removeItem(0);
      await tester.pumpAndSettle();

      // Total should be 15.0g (40 - 25)
      expect(state.totalCarbs, 15.0);
      expect(state.foodItems.any((item) => item.name == 'Apple'), isFalse);
    });

    testWidgets('Reset clears total and items', (WidgetTester tester) async {
      await tester.pumpWidget(const CarbTrackerApp());
      await tester.pumpAndSettle();

      final state = tester.state<CarbTrackerHomeState>(
        find.byType(CarbTrackerHome),
      );

      // Add items
      state.setState(() {
        state.foodItems.add(FoodItem(name: 'Apple', carbs: 25.0));
        state.foodItems.add(FoodItem(name: 'Banana', carbs: 27.0));
        state.showingDailyTotal = true;
      });
      await tester.pumpAndSettle();

      expect(state.totalCarbs, 52.0);
      expect(find.byTooltip('Today options'), findsOneWidget);

      // Invoke the clear directly — the menu's confirm dialog is covered in
      // clear_today_home_test.dart.
      state.resetTotalForTest();
      await tester.pumpAndSettle();

      // Verify total is back to 0
      expect(state.totalCarbs, 0.0);
      expect(state.foodItems, isEmpty);
    });

    testWidgets('Total calculation with decimal values',
        (WidgetTester tester) async {
      await tester.pumpWidget(const CarbTrackerApp());
      await tester.pumpAndSettle();

      final state = tester.state<CarbTrackerHomeState>(
        find.byType(CarbTrackerHome),
      );

      // Add items with decimal carb counts
      state.setState(() {
        state.foodItems.add(FoodItem(name: 'Item1', carbs: 12.5));
        state.foodItems.add(FoodItem(name: 'Item2', carbs: 8.3));
        state.foodItems.add(FoodItem(name: 'Item3', carbs: 5.7));
        state.showingDailyTotal = true;
      });
      await tester.pumpAndSettle();

      expect(state.totalCarbs, closeTo(26.5, 0.0001));

      // Remove item with 8.3g
      state.removeItem(1);
      await tester.pumpAndSettle();

      // Should be 18.2g (26.5 - 8.3)
      expect(state.totalCarbs, closeTo(18.2, 0.0001));
    });

    testWidgets('Delete updates total correctly', (WidgetTester tester) async {
      await tester.pumpWidget(const CarbTrackerApp());
      await tester.pumpAndSettle();

      final state = tester.state<CarbTrackerHomeState>(
        find.byType(CarbTrackerHome),
      );

      // Add items
      state.setState(() {
        state.foodItems.add(FoodItem(name: 'Apple', carbs: 25.0));
        state.foodItems.add(FoodItem(name: 'Banana', carbs: 27.0));
        state.showingDailyTotal = true;
      });
      await tester.pumpAndSettle();

      expect(state.totalCarbs, 52.0);

      // Simulate deleting the first item.
      state.removeItem(0);
      await tester.pumpAndSettle();

      // Total should update to 27.0g.
      expect(state.totalCarbs, 27.0);
      expect(state.foodItems.any((item) => item.name == 'Apple'), isFalse);
      expect(state.foodItems.any((item) => item.name == 'Banana'), isTrue);
    });

    testWidgets('Total persists correctly', (WidgetTester tester) async {
      // Set up initial saved food list and same-day marker.
      SharedPreferences.setMockInitialValues({
        'food_items':
            '[{"name":"Saved Item","carbs":42.5,"loggedAt":"2026-03-09T10:00:00.000","category":"snack"}]',
        'last_save_date': todayKey(),
      });

      await tester.pumpWidget(const CarbTrackerApp());
      await tester.pumpAndSettle();

      // Wait for async load to complete
      await tester.pump(const Duration(milliseconds: 100));

      final state = tester.state<CarbTrackerHomeState>(
        find.byType(CarbTrackerHome),
      );
      expect(state.totalCarbs, 42.5);
    });

    testWidgets('Full persistence cycle: add items, close, and reopen app',
        (WidgetTester tester) async {
      // Start with clean state
      SharedPreferences.setMockInitialValues({});

      // First app session - add items
      await tester.pumpWidget(const CarbTrackerApp());
      await tester.pumpAndSettle();

      final state = tester.state<CarbTrackerHomeState>(
        find.byType(CarbTrackerHome),
      );

      // Add multiple items
      state.setState(() {
        state.foodItems.add(FoodItem(name: 'Breakfast', carbs: 45.0));
        state.foodItems.add(FoodItem(name: 'Lunch', carbs: 60.0));
        state.showingDailyTotal = true;
      });
      await tester.pumpAndSettle();

      // Manually trigger save (simulating what happens in the real app).
      final prefs = await SharedPreferences.getInstance();
      final foodItemsJson =
          '[{"name":"Breakfast","carbs":45.0,"loggedAt":"2026-03-09T08:00:00.000","category":"breakfast"},'
          '{"name":"Lunch","carbs":60.0,"loggedAt":"2026-03-09T12:00:00.000","category":"lunch"}]';
      await prefs.setString('food_items', foodItemsJson);
        await prefs.setString('last_save_date', todayKey());

      // Verify in-memory total before restart.
      expect(state.totalCarbs, 105.0);

      // Simulate closing the app by disposing the widget
      await tester.pumpWidget(Container());

      // Simulate reopening the app (new session)
      await tester.pumpWidget(const CarbTrackerApp());
      await tester.pumpAndSettle();

      // Wait for async load to complete
      await tester.pump(const Duration(milliseconds: 100));

      // Current app behavior: food items are persisted and reloaded.
      final restoredState = tester.state<CarbTrackerHomeState>(
        find.byType(CarbTrackerHome),
      );

      // Verify total was restored
      expect(restoredState.totalCarbs, 105.0);
      expect(restoredState.foodItems.length, 2);
      expect(restoredState.foodItems.any((item) => item.name == 'Breakfast'),
          isTrue);
      expect(
          restoredState.foodItems.any((item) => item.name == 'Lunch'), isTrue);
    });

    testWidgets('resume after the day changed starts a new day',
        (WidgetTester tester) async {
      // The new-day path writes the widget's App Group data.
      stubHomeWidget();

      // The app starts with today's items...
      SharedPreferences.setMockInitialValues({
        'food_items':
            '[{"name":"Saved Item","carbs":42.5,"loggedAt":"2026-03-09T10:00:00.000","category":"snack"}]',
        'last_save_date': todayKey(),
      });

      await tester.pumpWidget(const CarbTrackerApp());
      await tester.pumpAndSettle();

      final state = tester.state<CarbTrackerHomeState>(
        find.byType(CarbTrackerHome),
      );
      expect(state.foodItems, isNotEmpty);

      // ...then stays suspended past the day boundary, so what it saved is
      // now yesterday's.
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('last_save_date', yesterdayKey());

      state.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(state.foodItems, isEmpty);
    });

    testWidgets(
        'resume after the day changed, with iCloud sync, imports Siri items into the new day',
        (WidgetTester tester) async {
      stubHomeWidget();
      final siriBuffer = stubSiriBuffer();
      stubCloudSync();

      SharedPreferences.setMockInitialValues({
        'food_items':
            '[{"name":"Pasta","carbs":60.0,"loggedAt":"2026-03-09T19:00:00.000","category":"dinner"},'
                '{"name":"Apple","carbs":25.0,"loggedAt":"2026-03-09T10:00:00.000","category":"snack"}]',
        'last_save_date': todayKey(),
      });

      await tester.pumpWidget(const CarbTrackerApp());
      await tester.pumpAndSettle();

      final state = tester.state<CarbTrackerHomeState>(
        find.byType(CarbTrackerHome),
      );
      expect(state.foodItems, hasLength(2));

      // Overnight the saved list becomes yesterday's, and Siri logs a food.
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('last_save_date', yesterdayKey());
      siriBuffer.add({
        'name': 'Toast',
        'carbs': 15,
        'loggedAt': DateTime.now().toUtc().toIso8601String(),
      });

      // Resume starts both the day reload and an iCloud pull, whose
      // _applyCloudData reloads again while the first reload is in flight.
      state.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(state.foodItems.map((f) => f.name), ['Toast']);

      // Let the 2-second "synced" badge timer from the iCloud push finish.
      await tester.pump(const Duration(seconds: 2));
    });
  });

  group('Edge Cases', () {
    testWidgets('Adding zero carb item', (WidgetTester tester) async {
      await tester.pumpWidget(const CarbTrackerApp());
      await tester.pumpAndSettle();

      final state = tester.state<CarbTrackerHomeState>(
        find.byType(CarbTrackerHome),
      );

      state.setState(() {
        state.foodItems.add(FoodItem(name: 'Water', carbs: 0.0));
        state.showingDailyTotal = true;
      });
      await tester.pumpAndSettle();

      expect(state.totalCarbs, 0.0);
      expect(state.foodItems.any((item) => item.name == 'Water'), isTrue);
    });

    testWidgets('Large carb values', (WidgetTester tester) async {
      await tester.pumpWidget(const CarbTrackerApp());
      await tester.pumpAndSettle();

      final state = tester.state<CarbTrackerHomeState>(
        find.byType(CarbTrackerHome),
      );

      state.setState(() {
        state.foodItems.add(FoodItem(name: 'Large Meal', carbs: 150.5));
        state.showingDailyTotal = true;
      });
      await tester.pumpAndSettle();

      expect(state.totalCarbs, 150.5);
    });

    testWidgets('Remove all items returns to zero',
        (WidgetTester tester) async {
      await tester.pumpWidget(const CarbTrackerApp());
      await tester.pumpAndSettle();

      final state = tester.state<CarbTrackerHomeState>(
        find.byType(CarbTrackerHome),
      );

      // Add items
      state.setState(() {
        state.foodItems.add(FoodItem(name: 'Apple', carbs: 25.0));
        state.foodItems.add(FoodItem(name: 'Banana', carbs: 27.0));
        state.showingDailyTotal = true;
      });
      await tester.pumpAndSettle();

      // Remove all items
      state.removeItem(1); // Remove Banana
      await tester.pumpAndSettle();
      state.removeItem(0); // Remove Apple
      await tester.pumpAndSettle();

      expect(state.totalCarbs, 0.0);
      expect(state.foodItems, isEmpty);
    });
  });

  group('iCloud sync', () {
    /// Three items today, of which the cloud says two were deleted on the
    /// other device.
    void seedThreeItemsToday() {
      SharedPreferences.setMockInitialValues({
        'food_items': jsonEncode([
          {
            'id': 'a',
            'name': 'Apple',
            'carbs': 25.0,
            'loggedAt': '2026-03-09T10:00:00.000',
            'category': 'snack'
          },
          {
            'id': 'b',
            'name': 'Bagel',
            'carbs': 48.0,
            'loggedAt': '2026-03-09T09:00:00.000',
            'category': 'breakfast'
          },
          {
            'id': 'c',
            'name': 'Cereal',
            'carbs': 30.0,
            'loggedAt': '2026-03-09T08:00:00.000',
            'category': 'breakfast'
          },
        ]),
        'last_save_date': todayKey(),
      });
    }

    Map<String, Object?> cloudPayloadDeleting(List<String> ids) => {
          'food_items': jsonEncode([
            {
              'id': 'a',
              'name': 'Apple',
              'carbs': 25.0,
              'loggedAt': '2026-03-09T10:00:00.000',
              'category': 'snack'
            },
            {
              'id': 'b',
              'name': 'Bagel',
              'carbs': 48.0,
              'loggedAt': '2026-03-09T09:00:00.000',
              'category': 'breakfast'
            },
            {
              'id': 'c',
              'name': 'Cereal',
              'carbs': 30.0,
              'loggedAt': '2026-03-09T08:00:00.000',
              'category': 'breakfast'
            },
          ]),
          'food_items_deleted': jsonEncode(ids),
          'last_save_date': todayKey(),
          'cloud_last_modified': DateTime.now().toIso8601String(),
        };

    /// Answers pulls with [payload]; pushes report failure, which the app
    /// shows as a failed sync and is not what these tests are about.
    void stubCloudSyncReturning(Map<String, Object?>? payload) {
      const channel = MethodChannel('com.carpecarb/cloudsync');
      messenger().setMockMethodCallHandler(channel,
          (call) async => call.method == 'pullFromCloud' ? payload : false);
      addTearDown(() => messenger().setMockMethodCallHandler(channel, null));
    }

    /// Delivers a remote change the way the native observer does, so the app
    /// merges it while the list is on screen.
    Future<void> sendRemoteChange(
        WidgetTester tester, Map<String, Object?> payload) async {
      await messenger().handlePlatformMessage(
        'com.carpecarb/cloudsync',
        const StandardMethodCodec()
            .encodeMethodCall(MethodCall('onRemoteChange', payload)),
        (_) {},
      );
      // The service debounces remote changes by 300ms.
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
    }

    /// Answers pulls with [payload], records what the app pushes, and reports
    /// [pushSucceeds] back the way the native side does.
    List<Map<Object?, Object?>> stubCloudSyncRecording({
      Map<String, Object?>? payload,
      bool pushSucceeds = true,
    }) {
      const channel = MethodChannel('com.carpecarb/cloudsync');
      final pushes = <Map<Object?, Object?>>[];
      messenger().setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'pullFromCloud':
            return payload;
          case 'pushToCloud':
            pushes.add((call.arguments as Map).cast<Object?, Object?>());
            return pushSucceeds;
        }
        return null;
      });
      addTearDown(() => messenger().setMockMethodCallHandler(channel, null));
      return pushes;
    }

    testWidgets('deleting an item pushes the delete, not just the shorter list',
        (WidgetTester tester) async {
      stubHomeWidget();
      seedThreeItemsToday();
      final pushes = stubCloudSyncRecording();

      await tester.pumpWidget(const CarbTrackerApp());
      await tester.pumpAndSettle();

      final state = tester.state<CarbTrackerHomeState>(
        find.byType(CarbTrackerHome),
      );
      state.removeItem(0);
      await tester.pumpAndSettle();

      // The marker has to be recorded before the save that pushes, or the
      // other device's copy merges straight back in.
      expect(pushes, isNotEmpty);
      expect(pushes.last['food_items_deleted'], contains('a'));
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('a push iCloud refused does not advance the sync timestamp',
        (WidgetTester tester) async {
      stubHomeWidget();
      seedThreeItemsToday();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('cloud_last_modified', 'before-the-failed-push');
      stubCloudSyncRecording(pushSucceeds: false);

      await tester.pumpWidget(const CarbTrackerApp());
      await tester.pumpAndSettle();

      final state = tester.state<CarbTrackerHomeState>(
        find.byType(CarbTrackerHome),
      );
      state.removeItem(0);
      await tester.pumpAndSettle();

      // Left alone, so the next change retries instead of assuming the other
      // device already has this one.
      expect(
          (await SharedPreferences.getInstance())
              .getString('cloud_last_modified'),
          'before-the-failed-push');
    });

    testWidgets('a push that landed does advance the sync timestamp',
        (WidgetTester tester) async {
      stubHomeWidget();
      seedThreeItemsToday();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('cloud_last_modified', 'before-the-push');
      stubCloudSyncRecording(pushSucceeds: true);

      await tester.pumpWidget(const CarbTrackerApp());
      await tester.pumpAndSettle();

      final state = tester.state<CarbTrackerHomeState>(
        find.byType(CarbTrackerHome),
      );
      state.removeItem(0);
      await tester.pumpAndSettle();

      expect(
          (await SharedPreferences.getInstance())
              .getString('cloud_last_modified'),
          isNot('before-the-push'));
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('a remote favourite change reaches the Favourites screen',
        (WidgetTester tester) async {
      stubHomeWidget();
      SharedPreferences.setMockInitialValues({
        'saved_foods': jsonEncode([
          {
            'id': 'f1',
            'name': 'Bagel',
            'carbs': 48.0,
            'loggedAt': '2026-03-09T09:00:00.000',
            'category': 'breakfast'
          },
        ]),
        'last_save_date': todayKey(),
      });
      stubCloudSyncReturning(null);

      await tester.pumpWidget(const CarbTrackerApp());
      await tester.pumpAndSettle();

      final state = tester.state<CarbTrackerHomeState>(
        find.byType(CarbTrackerHome),
      );
      state.switchToSettingsForTest();
      await tester.pumpAndSettle();
      expect(find.text('Bagel'), findsWidgets);

      final changedAt = DateTime.now().millisecondsSinceEpoch;
      await sendRemoteChange(tester, {
        'saved_foods': jsonEncode([
          {
            'id': 'f2',
            'name': 'Oatmeal',
            'carbs': 27.0,
            'loggedAt': '2026-03-09T08:00:00.000',
            'category': 'breakfast'
          },
        ]),
        'saved_foods_changes': jsonEncode({
          'oatmeal': {'updatedAt': changedAt, 'deleted': false},
          'bagel': {'updatedAt': changedAt, 'deleted': true},
        }),
        'last_save_date': todayKey(),
        'cloud_last_modified': DateTime.now().toIso8601String(),
      });

      // The screen keeps its own copy of the list; without being told to
      // reload it would write the pre-merge one back on the next edit.
      expect(find.text('Oatmeal'), findsWidgets);
      expect(find.text('Bagel'), findsNothing);
    });

    testWidgets(
        'a remote delete shortens the list on screen without a range error',
        (WidgetTester tester) async {
      stubHomeWidget();
      seedThreeItemsToday();
      // Nothing in the cloud at launch, so all three items render first —
      // and then the merge removes rows that are already on screen.
      stubCloudSyncReturning(null);

      await tester.pumpWidget(const CarbTrackerApp());
      await tester.pumpAndSettle();

      final state = tester.state<CarbTrackerHomeState>(
        find.byType(CarbTrackerHome),
      );
      expect(state.foodItems, hasLength(3));
      expect(find.text('Bagel'), findsOneWidget);

      await sendRemoteChange(tester, cloudPayloadDeleting(['b', 'c']));

      expect(state.foodItems.map((f) => f.name), ['Apple']);
      expect(find.text('Bagel'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a remote delete survives the next merge',
        (WidgetTester tester) async {
      stubHomeWidget();
      seedThreeItemsToday();
      stubCloudSyncReturning(cloudPayloadDeleting(['b', 'c']));

      await tester.pumpWidget(const CarbTrackerApp());
      await tester.pumpAndSettle();

      final state = tester.state<CarbTrackerHomeState>(
        find.byType(CarbTrackerHome),
      );
      expect(state.foodItems, hasLength(1));

      // A second pull of the same payload — the deleted items are still gone
      // rather than merging back in.
      state.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(state.foodItems.map((f) => f.name), ['Apple']);
      expect(tester.takeException(), isNull);
    });
  });

  group('unknown carbs', () {
    /// The food-name field: the first TextField on the home screen.
    String foodFieldText(WidgetTester tester) =>
        tester.widget<TextField>(find.byType(TextField).first).controller!.text;

    /// Manual entry shows a second field, for the carb number.
    Finder carbField() => find.byWidgetPredicate((w) =>
        w is TextField &&
        w.keyboardType == const TextInputType.numberWithOptions(decimal: true));

    /// Applies [result] while pumping frames, and returns once it's done.
    ///
    /// Awaiting it without pumping would stall on work that waits for a frame.
    /// pumpAndSettle can't be used either: the hand-off focuses the carb field,
    /// and a focused field's blinking cursor keeps scheduling frames, so it
    /// would never settle. So pump a bounded number of frames instead.
    Future<void> applyLookup(
        WidgetTester tester, CarbTrackerHomeState state, LookupResult result) async {
      var finished = false;
      state.applyLookupResultForTest(result).whenComplete(() => finished = true);
      for (var i = 0; i < 50 && !finished; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(finished, isTrue, reason: 'the lookup result never finished applying');
      // Past the snackbar's entrance animation.
      await tester.pump(const Duration(milliseconds: 500));
    }

    Future<CarbTrackerHomeState> pumpHome(WidgetTester tester) async {
      stubHomeWidget();
      // Logging a food saves and pushes to iCloud; an unstubbed channel never
      // answers in a widget test.
      stubCloudSync();
      await tester.pumpWidget(const CarbTrackerApp());
      await tester.pumpAndSettle();
      return tester.state<CarbTrackerHomeState>(find.byType(CarbTrackerHome));
    }

    testWidgets('a food with no carb value hands off to Manual entry, never 0 g',
        (WidgetTester tester) async {
      final state = await pumpHome(tester);

      await applyLookup(tester, state, LookupResult(
        items: [FoodItem(id: 'b', name: 'Burger', carbs: 30)],
        unknownCarbs: const ['Fries'],
      ));

      expect(state.foodItems.map((f) => f.name), ['Burger']);
      expect(find.text("Couldn't find carbs for Fries \u2014 enter it manually."),
          findsOneWidget);
      expect(foodFieldText(tester), 'Fries');
      expect(carbField(), findsOneWidget);
    });

    testWidgets('when nothing was found, nothing is logged and all are named',
        (WidgetTester tester) async {
      final state = await pumpHome(tester);

      await applyLookup(tester, state, const LookupResult(
        items: [],
        unknownCarbs: ['Fries', 'Shake'],
      ));

      expect(state.foodItems, isEmpty);
      expect(
          find.text(
              "Couldn't find carbs for Fries and Shake \u2014 enter them manually."),
          findsOneWidget);
      expect(foodFieldText(tester), 'Fries');
    });

    testWidgets('a lookup where everything was found stays in lookup mode',
        (WidgetTester tester) async {
      final state = await pumpHome(tester);

      await applyLookup(tester, state, LookupResult(
        items: [FoodItem(id: 'b', name: 'Burger', carbs: 30)],
      ));

      expect(state.foodItems.map((f) => f.name), ['Burger']);
      expect(carbField(), findsNothing);
    });
  });
  group('saved foods', () {
    testWidgets('adding the same favourite twice logs two distinct entries',
        (WidgetTester tester) async {
      stubHomeWidget();
      stubCloudSync();
      SharedPreferences.setMockInitialValues({'last_save_date': todayKey()});

      await tester.pumpWidget(const CarbTrackerApp());
      await tester.pumpAndSettle();

      final state = tester.state<CarbTrackerHomeState>(
        find.byType(CarbTrackerHome),
      );
      final favourite = FoodItem(
        id: 'saved-1',
        name: 'Bagel',
        carbs: 48,
        loggedAt: DateTime(2026, 9, 1, 8),
      );

      state.addSavedFoodForTest(favourite);
      await tester.pump(const Duration(milliseconds: 50));
      state.addSavedFoodForTest(favourite);
      await tester.pump(const Duration(milliseconds: 50));

      expect(state.foodItems, hasLength(2));
      // Same id or millisecond would make one delete remove both from Health.
      expect(state.foodItems[0].id, isNot(state.foodItems[1].id));
      expect(state.foodItems[0].id, isNot('saved-1'));
      expect(state.foodItems[0].loggedAt.millisecondsSinceEpoch,
          isNot(state.foodItems[1].loggedAt.millisecondsSinceEpoch));
      await tester.pump(const Duration(seconds: 2));
    });
  });
}
