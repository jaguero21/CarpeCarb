import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:keyboard_actions/keyboard_actions.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:home_widget/home_widget.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'firebase_options.dart';
import 'dart:convert';
import 'dart:io';
import 'services/lookup_api.dart';
import 'services/perplexity_firebase_service.dart';
import 'services/health_kit_service.dart';
import 'services/premium_service.dart';
import 'services/purchase_service.dart';
import 'services/rating_prompt.dart';
import 'services/cloud_sync_service.dart';
import 'services/siri_buffer_service.dart';
import 'services/recent_foods.dart';
import 'services/siri_import.dart';
import 'services/sync_merge.dart';
import 'services/sync_payload.dart';
import 'services/sync_store.dart';
import 'models/clear_today.dart';
import 'models/food_item.dart';
import 'models/food_source.dart';
import 'models/meal_sections.dart';
import 'models/quick_log.dart';
import 'models/server_quota.dart';
import 'models/serving_info.dart';
import 'screens/onboarding_screen.dart';
import 'screens/recipe_input_screen.dart';
import 'screens/settings_page.dart';
import 'config/app_colors.dart';
import 'config/app_theme.dart';
import 'config/storage_keys.dart';
import 'utils/a11y_labels.dart';
import 'utils/date_format.dart';
import 'utils/day_key.dart';
import 'utils/input_validation.dart';
import 'utils/lookup_progress.dart';
import 'utils/picked_time.dart';
import 'utils/snack_bars.dart';
import 'utils/user_facing_exception.dart';
import 'widgets/appear_once.dart';
import 'widgets/entry_mode_link.dart';
import 'widgets/example_prompts.dart';
import 'widgets/food_item_card.dart';
import 'widgets/meal_section_header.dart';
import 'widgets/quick_log_chips.dart';
import 'widgets/serving_picker.dart';
import 'widgets/time_meal_row.dart';

Future<void> main() async {
  // Ensure Flutter is initialized
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize Firebase
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );

  // Sign in anonymously so Cloud Functions can verify the caller is our app.
  // This is non-blocking for existing signed-in users.
  if (FirebaseAuth.instance.currentUser == null) {
    try {
      await FirebaseAuth.instance.signInAnonymously();
    } catch (e) {
      // Auth failure is non-fatal — the app works without it, but Cloud
      // Functions will reject requests until this is resolved.
      if (kDebugMode) debugPrint('Anonymous sign-in failed: $e');
    }
  }

  // Listen for App Store transactions for as long as the app runs. Started
  // here rather than from a screen because the transactions that matter most
  // are the ones that arrive when no screen is waiting: an Ask to Buy approved
  // hours later, or one StoreKit re-delivers after a crash.
  PurchaseService.instance.start();

  // Initialize HomeWidget for iOS widget data sharing
  HomeWidget.setAppGroupId(StorageKeys.appGroupId);

  runApp(const CarbTrackerApp());
}

class CarbTrackerApp extends StatelessWidget {
  const CarbTrackerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CarpeCarb',
      debugShowCheckedModeBanner: false,
      theme: lightTheme(),
      darkTheme: darkTheme(),
      themeMode: ThemeMode.system,
      home: const CarbTrackerHome(),
    );
  }
}

enum _CloudSyncState { idle, syncing, synced, error }

class CarbTrackerHome extends StatefulWidget {
  const CarbTrackerHome({super.key});

  @override
  State<CarbTrackerHome> createState() => CarbTrackerHomeState();
}

// Made public for testing
class CarbTrackerHomeState extends State<CarbTrackerHome>
    with WidgetsBindingObserver {
  final TextEditingController _foodController = TextEditingController();
  final TextEditingController _carbController = TextEditingController();
  final FocusNode _foodFocusNode = FocusNode();
  final FocusNode _carbFocusNode = FocusNode();

  /// Foods added since the last frame, whose rows fade in. Rows already
  /// there when the list loads just appear.
  final Set<String> _arrivingIds = {};

  void _markArriving(Iterable<FoodItem> items) {
    _arrivingIds.addAll(items.map((item) => item.id));
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _arrivingIds.clear());
  }

  PerplexityFirebaseService _perplexityService = PerplexityFirebaseService();

  @visibleForTesting
  set perplexityService(PerplexityFirebaseService service) =>
      _perplexityService = service;

  HealthKitService _healthKitService = HealthKitService();

  @visibleForTesting
  set healthKitService(HealthKitService service) => _healthKitService = service;

  /// The last clear, for the test hook below.
  ({List<FoodItem> cleared, Future<Set<String>> healthDeleted, String day})?
      _lastClear;

  /// Lets VoiceOver's tap on the TODAY header's ⋯ open its menu.
  final _todayMenuKey = GlobalKey<PopupMenuButtonState<void>>();

  RatingPrompt _ratingPrompt = RatingPrompt();

  @visibleForTesting
  set ratingPrompt(RatingPrompt prompt) => _ratingPrompt = prompt;

  final PremiumService _premiumService = PremiumService();
  StreamSubscription<PurchaseOutcome>? _purchaseOutcomes;
  final CloudSyncService _cloudSyncService = CloudSyncService();
  final SyncStore _syncStore = SyncStore();
  final RecentFoods _recentFoods = RecentFoods();

  /// Remembers foods that just joined today, for the quick-add row. Never
  /// fails loudly: logging doesn't depend on it. [quickAdd] is for foods
  /// logged again from a chip or the saved list, which deleting keeps.
  Future<void> _recordRecent(Iterable<FoodItem> items,
      {bool quickAdd = false}) async {
    try {
      await _recentFoods.record(items, DateTime.now(), quickAdd: quickAdd);
    } catch (e) {
      if (kDebugMode) debugPrint('Recording recent foods failed: $e');
    }
    await _reloadQuickLog();
  }

  List<QuickLogChip> _quickChips = const [];

  /// Whether the quick-add row has loaded at least once. The examples wait
  /// for it, so someone with saved foods never sees them flash at launch.
  bool _quickLogLoaded = false;

  @visibleForTesting
  List<QuickLogChip> get quickChips => _quickChips;

  /// Rebuilds the quick-add row from saved foods and recent foods.
  Future<void> _reloadQuickLog() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = parseFoodItems(prefs.getString(StorageKeys.savedFoods));
      final recent = await _recentFoods.load(DateTime.now());
      if (!mounted) return;
      setState(() {
        _quickChips = quickLogChips(saved: saved, recent: recent);
        _quickLogLoaded = true;
      });
    } catch (e) {
      if (kDebugMode) debugPrint('Loading quick-add foods failed: $e');
      if (mounted) setState(() => _quickLogLoaded = true);
    }
  }

  final SiriBufferService _siriBuffer = SiriBufferService();
  bool _isManualEntryMode = false;

  /// The carbs field is showing because a lookup found no carbs, not because
  /// the user asked for it; adding that food goes back to lookup.
  bool _carbsFieldFromHandoff = false;

  List<FoodItem> foodItems = [];
  double get totalCarbs =>
      foodItems.fold(0.0, (sum, item) => sum + item.carbs);
  bool isLoading = false;

  // Cached computed values — updated by _invalidateFoodCaches()
  double _cachedTotalCarbs = 0;
  double _cachedTotalProtein = 0;
  double _cachedTotalFat = 0;
  double _cachedTotalFiber = 0;
  double _cachedTotalCalories = 0;
  bool _cachedHasMacros = false;
  List<MealSection> _cachedMealSections = [];

  void _invalidateFoodCaches() {
    _cachedTotalCarbs = foodItems.fold(
      0.0,
      (sum, item) => sum + item.carbs,
    );
    var protein = 0.0, fat = 0.0, fiber = 0.0, cal = 0.0;
    var hasMacros = false;
    for (final i in foodItems) {
      protein += i.protein ?? 0;
      fat += i.fat ?? 0;
      fiber += i.fiber ?? 0;
      cal += i.calories ?? 0;
      if (!hasMacros && i.hasMacros) hasMacros = true;
    }
    _cachedTotalProtein = protein;
    _cachedTotalFat = fat;
    _cachedTotalFiber = fiber;
    _cachedTotalCalories = cal;
    _cachedHasMacros = hasMacros;
    _cachedMealSections = mealSections(foodItems);
  }

  /// Seconds the current lookup has run, for the status line under the Add
  /// Food button. Counted by a timer rather than read from the clock, so the
  /// messages follow the same time the tests drive.
  final ValueNotifier<int> _lookupSeconds = ValueNotifier<int>(0);
  Timer? _lookupTicker;

  void _startLookupProgress() {
    _lookupTicker?.cancel();
    _lookupSeconds.value = 0;
    // timer.tick, not a count of callbacks: a periodic Timer skips the ticks
    // it missed after backgrounding or jank without calling back, but tick
    // still counts the real seconds that passed.
    _lookupTicker = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (mounted) _lookupSeconds.value = timer.tick;
    });
  }

  void _stopLookupProgress() {
    _lookupTicker?.cancel();
    _lookupTicker = null;
  }

  /// Whether the lookup status line is still being ticked. Exposed so a test
  /// can check the timer stops: time passing can't show it, because the status
  /// line is hidden once the lookup ends.
  @visibleForTesting
  bool get lookupTickerActive => _lookupTicker?.isActive ?? false;

  bool showingDailyTotal = false;
  double? dailyCarbGoal;
  double? proteinGoal;
  double? fatGoal;
  double? fiberGoal;
  double? caloriesGoal;
  int resetHour = 0;
  int _currentPage = 0; // 0 = home, 1 = settings
  int _settingsInitialTab = 0;
  int _favoritesVersion = 0;
  /// Fires when the app's day changes, so an app left open past the reset
  /// hour rolls over instead of showing yesterday until the next resume.
  Timer? _dayBoundaryTimer;

  /// The moment the day-boundary timer is armed for. Exposed so a test can
  /// check it: the timer's own delay isn't observable, and arming it against
  /// the wrong reset hour is silent until yesterday's carbs appear in today.
  @visibleForTesting
  DateTime? scheduledDayBoundary;

  int _loadSavedDataToken = 0;
  int _importSiriItemsToken = 0;
  bool _healthKitSyncError = false;
  bool _checkingSharedRecipe = false;
  _CloudSyncState _cloudSyncState = _CloudSyncState.idle;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _premiumService.init().then((_) {
      if (mounted) setState(() {});
      _initCloudSync();
    });
    _loadSavedData();
    _checkWidgetLaunch();
    _watchForLatePurchases();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _maybeShowDisclaimerThenOnboarding();
      // Check for shared recipe text on cold start (e.g. opened via share
      // extension URL scheme).  The resume lifecycle handler covers the
      // warm-start case; this covers the cold-start case.
      _checkSharedRecipeText();
    });
  }

  /// Tells the user about a purchase that unlocked itself.
  ///
  /// A transaction can land with nothing waiting on it — Ask to Buy approved
  /// later, or StoreKit re-delivering one after a crash. PurchaseService has
  /// already granted premium by this point; without this the paywall would
  /// just silently disappear for someone who was charged days ago.
  void _watchForLatePurchases() {
    _purchaseOutcomes = PurchaseService.instance.outcomes.listen((outcome) {
      if (!outcome.isGranted || !outcome.unattended || !mounted) return;
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Your App Store purchase went through — premium is '
              'now active.'),
          duration: Duration(seconds: 4),
        ),
      );
    });
  }

  Future<void> _maybeShowDisclaimerThenOnboarding(
  ) async {
    final prefs =
        await SharedPreferences.getInstance();
    final disclaimerDone =
        prefs.getBool(StorageKeys.disclaimerAccepted) ==
            true;

    // Show the disclaimer dialog if the user has not
    // yet agreed.
    if (!disclaimerDone) {
      if (!mounted) return;
      await _showDisclaimer(prefs);
    }

    // Re-read after the dialog — the user may have
    // tapped "Not Now" without accepting.
    final accepted =
        prefs.getBool(StorageKeys.disclaimerAccepted) ==
            true;

    // Show onboarding if not completed and the user
    // accepted the disclaimer. Existing users who
    // already had disclaimerAccepted skip this.
    final onboardingDone =
        prefs.getBool(StorageKeys.onboardingComplete) ==
            true;
    if (!onboardingDone && accepted && !disclaimerDone) {
      if (!mounted) return;
      await showGeneralDialog<void>(
        context: context,
        barrierDismissible: false,
        barrierColor: Colors.black,
        pageBuilder: (_, __, ___) => OnboardingScreen(
          onComplete: () async {
            await prefs.setBool(
              StorageKeys.onboardingComplete,
              true,
            );
            if (!context.mounted) return;
            Navigator.pop(context);
          },
        ),
      );
    }

    if (mounted) {
      _foodFocusNode.requestFocus();
      if (Platform.isIOS) {
        _healthKitService.requestAuthorization();
      }
    }
  }

  Future<void> _showDisclaimer(
    SharedPreferences prefs,
  ) async {
    final colorScheme =
        Theme.of(context).colorScheme;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierColor:
          Colors.black.withValues(alpha: 0.4),
      builder: (context) {
        return AlertDialog(
          backgroundColor: colorScheme.surface
              .withValues(alpha: 0.97),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          scrollable: true,
          title: Row(
            children: [
              Icon(
                Icons.info_outline,
                color: AppColors.honey,
                size: 22,
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Before You Start',
                  style: TextStyle(fontSize: 18),
                ),
              ),
            ],
          ),
          content: Text(
            'CarpeCarb provides general nutrition '
            'information for reference purposes '
            'only.\n\n'
            'The carbohydrate and nutrition data '
            'shown in this app is not medical advice '
            'and should not be used to make medical '
            'or dietary decisions.\n\n'
            'To look up nutrition, CarpeCarb sends '
            'the food you type to Perplexity, a '
            'third-party AI service. Only the food '
            'description is sent \u2014 never your '
            'name, your contact details, or your '
            'Apple Health data.\n\n'
            'Always consult a qualified healthcare '
            'professional before making changes to '
            'your diet, especially if you have '
            'diabetes, a metabolic condition, or any '
            'other health concern.',
            style: TextStyle(
              fontSize: 14,
              height: 1.55,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          actions: [
            SizedBox(
              width: double.infinity,
              child: Container(
                decoration: BoxDecoration(
                  gradient: AppColors.primaryGradient,
                  borderRadius:
                      BorderRadius.circular(14),
                ),
                child: TextButton(
                  onPressed: () async {
                    await prefs.setBool(
                      StorageKeys.disclaimerAccepted,
                      true,
                    );
                    if (context.mounted) {
                      Navigator.pop(context);
                    }
                  },
                  style: TextButton.styleFrom(
                    padding:
                        const EdgeInsets.symmetric(
                      vertical: 14,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius:
                          BorderRadius.circular(14),
                    ),
                  ),
                  child: const Text(
                    'I Agree',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 15,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 4),
            Center(
              child: TextButton(
                onPressed: () =>
                    Navigator.pop(context),
                child: Text(
                  'Not Now',
                  style: TextStyle(
                    color: colorScheme
                        .onSurfaceVariant,
                    fontSize: 14,
                  ),
                ),
              ),
            ),
          ],
          actionsPadding:
              const EdgeInsets.fromLTRB(20, 4, 20, 20),
        );
      },
    );
  }

  Future<void> _initCloudSync() async {
    // Before the first merge: goals set on an older build have no timestamp,
    // which reads as "never set here" and loses to a device that has none.
    await _syncStore.stampExistingSettings();
    await _cloudSyncService.startListening(_onRemoteCloudChange);
    final pulled = await _cloudSyncService.pullFromCloud();
    // Merged unconditionally: merging is safe to repeat, and the timestamp
    // gate this replaced skipped remote changes whenever this device had
    // pushed more recently than the change it was ignoring.
    if (pulled != null && mounted) await _applyCloudData(pulled);
  }

  void _onRemoteCloudChange(Map<String, dynamic>? data) {
    if (data != null && mounted) _applyCloudData(data);
  }

  /// Pushes this device's state to iCloud: today's items and what was deleted
  /// today, the favourites and when each last changed, and the settings with
  /// the time they were last changed here. The other device needs all of it to
  /// merge instead of resurrecting what this one deleted.
  ///
  /// Call after the local change has been written to SharedPreferences —
  /// the payload is built from what is stored, not from in-memory state.
  Future<void> _pushLocalState() async {
    if (!_premiumService.isCloudSyncEnabled) return;
    final prefs = await SharedPreferences.getInstance();
    final state = await _syncStore.read(_todayString());
    final timestamp = DateTime.now();
    final pushed =
        await _pushToCloud(encodeSyncPayload(state, timestamp: timestamp));
    // Only advance the local timestamp when the push really landed, so a push
    // that failed (iCloud signed out) is retried on the next change.
    if (pushed) {
      await prefs.setString(
          StorageKeys.cloudLastModified, timestamp.toIso8601String());
    }
  }

  /// Merges a cloud payload into local data, then reloads the UI.
  ///
  /// The merge keeps both devices' items and favourites, honours deletes from
  /// either side, and takes the newer settings — see
  /// `lib/services/sync_merge.dart`. Launch, resume and a live remote change
  /// all come through here.
  Future<void> _applyCloudData(Map<String, dynamic> data) async {
    final prefs = await SharedPreferences.getInstance();
    final cloud = decodeSyncPayload(data);
    // Read, merge and write as one step, so a delete or favourite edit made
    // while this runs isn't dropped by the write that follows it.
    final merged = await _syncStore.mergeInto(
      _todayString(),
      (local) =>
          mergeSyncState(local: local, cloud: cloud, now: DateTime.now()),
    );

    // Kept as a record of what this device last saw, for support and for the
    // sync indicator; the decision to pull is the native side's, which holds
    // its own copy. Nothing in Dart reads this back.
    if (data[StorageKeys.cloudLastModified] is String) {
      await prefs.setString(StorageKeys.cloudLastModified,
          data[StorageKeys.cloudLastModified] as String);
    }

    // The Favourites screen keeps its own copy; without this it would write
    // its pre-merge list back over the merged one when the user edits there.
    if (mounted) setState(() => _favoritesVersion++);
    if (mounted) await _loadSavedData();

    // Push back only what the cloud is missing. When both sides already agree
    // the merge changes nothing, neither device pushes, and the pair settles
    // instead of answering each other's pushes forever.
    if (syncStateDiffers(merged, cloud)) await _pushLocalState();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      // A purchase held during a network blip is granted as soon as the user
      // is back, not only at the next launch.
      PurchaseService.instance.retryHeldTransactions();
      _scheduleDayBoundary();
      if (!_premiumService.isCloudSyncEnabled) {
        _onResumed();
        _cloudSyncService.stopListening();
        return;
      }
      // Merge only once the resume has dealt with a new day. The other way
      // round, the merge's write can land before the new-day branch clears
      // yesterday, taking today's merged items with it — and the push-back
      // then sends an empty today to the other device.
      _onResumed().then((_) {
        if (!mounted) return;
        _cloudSyncService.pullFromCloud().then((pulled) {
          if (pulled != null && mounted) _applyCloudData(pulled);
        });
      });
    }
  }

  /// On resume, start a new day if the app was suspended across the day
  /// boundary (its in-memory list is still yesterday's); otherwise just pick
  /// up Siri items. `_loadSavedData`'s new-day branch imports Siri items itself.
  /// Arms a timer for the next moment the app's day changes.
  ///
  /// Nothing used to happen at that moment: an app left open past the reset
  /// hour kept yesterday's list, and Siri and the widget — which roll over on
  /// their own — disagreed with it until the user left and came back. At the
  /// boundary this runs the same rollover a resume does, then re-arms.
  ///
  /// Armed from `_loadSavedData`, once the reset hour is loaded — not from
  /// initState, where it would still be the default of 0. Re-armed on resume
  /// and when Settings changes the reset hour. Dart timers do not run while
  /// the app is suspended; a boundary missed that way is caught by the resume
  /// itself.
  void _scheduleDayBoundary() {
    _dayBoundaryTimer?.cancel();
    final now = DateTime.now();
    // A second past the boundary, so `_todayString()` is certain to have moved
    // on when the rollover checks it.
    final boundary = nextDayBoundary(now, resetHour);
    scheduledDayBoundary = boundary;
    final delay = boundary.difference(now) + const Duration(seconds: 1);
    _dayBoundaryTimer = Timer(delay, () {
      if (!mounted) return;
      _onResumed().whenComplete(() {
        if (mounted) _scheduleDayBoundary();
      });
    });
  }

  Future<void> _onResumed() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final lastSaveDate = prefs.getString(StorageKeys.lastSaveDate);
    if (lastSaveDate != null && lastSaveDate != _todayString()) {
      await _loadSavedData();
    } else {
      await _importSiriLoggedItems();
    }
    await _checkSharedRecipeText();
  }

  /// Checks the App Group UserDefaults for text written by the share
  /// extension.  If present, clears the slot and pushes [RecipeInputScreen]
  /// pre-filled with the text so the user can analyse the shared recipe.
  Future<void> _checkSharedRecipeText() async {
    if (!mounted || _checkingSharedRecipe) return;
    _checkingSharedRecipe = true;
    try {
      final text = await HomeWidget.getWidgetData<String>(
        StorageKeys.sharedRecipeText,
      );
      if (text == null || text.isEmpty) return;
      // Clear immediately so a second resume doesn't
      // re-open the same recipe. Use empty string instead
      // of null — NSUserDefaults rejects nil values.
      await HomeWidget.saveWidgetData<String>(
        StorageKeys.sharedRecipeText,
        '',
      );
      if (!mounted) return;
      // Dismiss the keyboard before navigating so the
      // TextInput system doesn't collide with
      // RecipeInputScreen's text field.
      FocusManager.instance.primaryFocus?.unfocus();
      final item =
          await Navigator.of(context).push<FoodItem?>(
        MaterialPageRoute(
          builder: (_) => RecipeInputScreen(
            initialText: text,
            premiumService: _premiumService,
          ),
        ),
      );
      if (!mounted || item == null) return;
      _addRecipeResult(item);
    } finally {
      _checkingSharedRecipe = false;
    }
  }

  /// Inserts a food item returned by [RecipeInputScreen] into the food list,
  /// saves data, updates the widget, and writes to HealthKit if enabled.
  /// Called from both [_checkSharedRecipeText] and [_openRecipeScreen].
  void _addRecipeResult(FoodItem item) {
    setState(() {
      foodItems.insert(0, item);
      _markArriving([item]);
      showingDailyTotal = false;
      _invalidateFoodCaches();
    });
    HapticFeedback.lightImpact();
    unawaited(_saveData());
    unawaited(_updateWidget());
    if (_premiumService.isHealthSyncEnabled) {
      _writeToHealthKit(item);
    }
  }

  Future<void> _checkWidgetLaunch() async {
    final uri = await HomeWidget.initiallyLaunchedFromHomeWidget();
    if (uri != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _foodFocusNode.requestFocus();
      });
    }
  }

  Future<void> _updateWidget() async {
    await HomeWidget.saveWidgetData<double>(
        StorageKeys.widgetTotalCarbs, totalCarbs);
    await HomeWidget.saveWidgetData<String>(
      StorageKeys.widgetLastFoodName,
      foodItems.isNotEmpty ? foodItems.first.name : '',
    );
    await HomeWidget.saveWidgetData<double>(
      StorageKeys.widgetLastFoodCarbs,
      foodItems.isNotEmpty ? foodItems.first.carbs : 0.0,
    );
    await HomeWidget.saveWidgetData<double>(
        StorageKeys.widgetDailyCarbGoal, dailyCarbGoal ?? 0.0);
    await _saveWidgetDay();
    await HomeWidget.updateWidget(iOSName: StorageKeys.widgetName);
  }

  /// Tells Siri and the widget which day the stored totals belong to.
  Future<void> _saveWidgetDay() async {
    await HomeWidget.saveWidgetData<String>(
        StorageKeys.widgetDayKey, _todayString());
    await HomeWidget.saveWidgetData<int>(StorageKeys.widgetResetHour, resetHour);
  }

  Future<void> _loadSavedData() async {
    final token = ++_loadSavedDataToken;
    final prefs = await SharedPreferences.getInstance();
    if (!mounted || token != _loadSavedDataToken) return;
    final savedGoal = prefs.getDouble(StorageKeys.dailyCarbGoal);
    final savedResetHour = prefs.getInt(StorageKeys.dailyResetHour) ?? 0;
    resetHour = savedResetHour;
    // Armed here, once the reset hour is actually known — both at launch and
    // when a reset hour arrives from another device through iCloud, which
    // also comes through this load.
    _scheduleDayBoundary();
    proteinGoal = prefs.getDouble(StorageKeys.proteinGoal);
    fatGoal = prefs.getDouble(StorageKeys.fatGoal);
    fiberGoal = prefs.getDouble(StorageKeys.fiberGoal);
    caloriesGoal = prefs.getDouble(StorageKeys.caloriesGoal);
    final lastSaveDate = prefs.getString(StorageKeys.lastSaveDate);
    final isNewDay = lastSaveDate != null && lastSaveDate != _todayString();

    if (isNewDay) {
      // New day — reset everything. The delete markers go with the items
      // they belong to; yesterday's cloud payload is ignored by the merge.
      await _syncStore.clearDay();
      await prefs.remove(StorageKeys.lastSaveDate);
      await prefs.setDouble(StorageKeys.totalCarbs, 0.0);
      await HomeWidget.saveWidgetData<double>(
          StorageKeys.widgetTotalCarbs, 0.0);
      await HomeWidget.saveWidgetData<String>(
          StorageKeys.widgetLastFoodName, '');
      await HomeWidget.saveWidgetData<double>(
          StorageKeys.widgetLastFoodCarbs, 0.0);
      await _saveWidgetDay();
      await HomeWidget.updateWidget(iOSName: StorageKeys.widgetName);
      if (!mounted || token != _loadSavedDataToken) return;
      setState(() {
        foodItems = [];
        dailyCarbGoal = savedGoal;
        _invalidateFoodCaches();
      });
      await _reloadQuickLog();
      // Siri may have logged food this morning before the app was opened.
      await _importSiriLoggedItems();
      return;
    }

    // Same day — restore food list
    final itemsJson = prefs.getString(StorageKeys.foodItems);
    List<FoodItem> loadedItems = [];
    if (itemsJson != null) {
      try {
        final List<dynamic> decoded = jsonDecode(itemsJson);
        loadedItems = decoded
            .map((item) => FoodItem.fromJson(item as Map<String, dynamic>))
            .toList();
      } catch (e) {
        if (kDebugMode) debugPrint('Failed to decode saved food_items: $e');
      }
    }

    if (!mounted || token != _loadSavedDataToken) return;
    setState(() {
      foodItems = loadedItems;
      dailyCarbGoal = savedGoal;
      _invalidateFoodCaches();
    });

    await _reloadQuickLog();
    // Pick up any food items logged via Siri while the app was closed
    await _importSiriLoggedItems();
  }

  Future<void> _importSiriLoggedItems() async {
    final token = ++_importSiriItemsToken;
    // Let a just-replaced list rebuild first (a new day, or a reload that
    // swapped in fewer items), so the rows added below are the only ones
    // that animate in.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || token != _importSiriItemsToken) return;
    // Taken and cleared in one native step: a Siri log that lands while this
    // runs is kept for the next import instead of being overwritten.
    final siriItemsJson = await _siriBuffer.takeLoggedItems();
    if (!mounted || token != _importSiriItemsToken) return;
    if (siriItemsJson == null) return;

    try {
      final siri =
          SiriImport.parse(siriItemsJson, DateTime.now(), resetHour);
      if (siri.today.isEmpty && siri.earlier.isEmpty) return;

      // Insert one at a time, so each one gets its own entrance animation.
      for (final foodItem in siri.today) {
        if (!mounted || token != _importSiriItemsToken) return;
        setState(() {
          foodItems.insert(0, foodItem);
          _markArriving([foodItem]);
          _invalidateFoodCaches();
        });
      }

      await _saveData();
      await _updateWidget();
      // After the save: recents are a convenience, and waiting on them here
      // would leave the inserted foods unsaved while a merge reloads the list.
      if (siri.today.isNotEmpty) unawaited(_recordRecent(siri.today));

      // Items from an earlier day stay out of today's list but still go to
      // Apple Health at the time they were logged.
      if (_premiumService.isHealthSyncEnabled) {
        for (final foodItem in [...siri.today, ...siri.earlier]) {
          _writeToHealthKit(foodItem);
        }
      }
    } catch (e) {
      if (kDebugMode) debugPrint('Failed to import Siri logged items: $e');
    }
  }

  Future<void> _saveData() async {
    // Queued behind any merge in flight, so the two can't overwrite each
    // other's writes. The push happens afterwards, outside the queue, so a
    // slow channel call doesn't hold up the next save.
    await _syncStore.exclusively(() async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(StorageKeys.totalCarbs, totalCarbs);
      if (dailyCarbGoal != null) {
        await prefs.setDouble(StorageKeys.dailyCarbGoal, dailyCarbGoal!);
      } else {
        await prefs.remove(StorageKeys.dailyCarbGoal);
      }
      final itemsJson = jsonEncode(foodItems.map((f) => f.toJson()).toList());
      await prefs.setString(StorageKeys.foodItems, itemsJson);
      await prefs.setString(StorageKeys.lastSaveDate, _todayString());
    });

    await _pushLocalState();
  }

  String _todayString() => dayKey(DateTime.now(), resetHour);

  String? _validateFoodInput(String input) {
    // Use hardened validation from InputValidation utility
    // Protects against: control chars, prompt injection, SQL syntax, etc.
    return InputValidation.validateFoodInput(input);
  }

  Future<void> _addFood() async {
    // Return in the food field and the keyboard toolbar reach this without the
    // Add button, which is the only thing that checks a lookup is running. A
    // duplicate lookup would log the same carbs twice.
    if (isLoading) return;

    final foodText = _foodController.text.trim();

    // Validate input
    final validationError = _validateFoodInput(foodText);
    if (validationError != null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(validationError),
            backgroundColor: AppColors.honey.withValues(alpha: 0.9),
            duration: const Duration(seconds: 3),
          ),
        );
      }
      return;
    }

    // Fast pre-check for free users; the server enforces the real limit.
    if (_premiumService.hasReachedDailyLimit) {
      if (mounted) _showLookupLimitDialog();
      return;
    }

    // Dismiss keyboard so the user can see results
    _dismissKeyboard();

    setState(() {
      isLoading = true;
    });
    _startLookupProgress();
    final ticker = _lookupTicker;

    try {
      final result = await _perplexityService.getMultipleCarbCounts(foodText);
      final quota = result.quota;
      if (quota != null) await _premiumService.applyServerQuota(quota);

      if (!mounted) return;
      await _applyLookupResult(result);
    } on DailyLimitReachedException catch (e) {
      final limit = e.limit ?? _premiumService.dailyLookupLimit;
      await _premiumService.applyServerQuota(ServerQuota(
          premium: false, used: e.used ?? limit, limit: limit, dayKey: e.dayKey));
      if (!mounted) return;
      _stopLookupProgress();
      setState(() {
        isLoading = false;
      });
      _showLookupLimitDialog();
    } catch (e) {
      if (!mounted) return;
      _stopLookupProgress();
      setState(() {
        isLoading = false;
      });

      if (mounted) {
        final errorMessage = e is UserFacingException
            ? e.message
            : 'Something went wrong. Please try again.';

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(errorMessage),
            backgroundColor: AppColors.terracotta.withValues(alpha: 0.9),
            duration: const Duration(seconds: 4),
            persist: snackBarPersists(context),
            action: SnackBarAction(
              label: 'Dismiss',
              textColor: Colors.white,
              onPressed: () {},
            ),
          ),
        );
      }
    } finally {
      // The result and error paths stop the ticker as soon as they know, but
      // this lookup can end after the user has started another (the button is
      // free again while the result is still being saved). Stop only this
      // lookup's own ticker.
      if (identical(_lookupTicker, ticker)) _stopLookupProgress();
    }
  }

  /// Logs the foods a lookup found and hands any it couldn't find a carb value
  /// for to Manual entry, so they're never logged as a guess.
  Future<void> _applyLookupResult(LookupResult result) async {
    final items = result.items;

    _stopLookupProgress();
    setState(() {
      isLoading = false;
      showingDailyTotal = false;
      _foodController.clear();
    });

    if (items.isNotEmpty) {
      // Inserted in reverse so the foods keep the order the lookup found them in.
      setState(() {
        for (final item in items.reversed) {
          foodItems.insert(0, item);
        }
        _markArriving(items);
        _invalidateFoodCaches();
      });
      unawaited(_recordRecent(items));

      HapticFeedback.lightImpact();

      await _saveData();
      await _updateWidget();

      // Write each item to HealthKit
      for (final item in items) {
        _writeToHealthKit(item);
      }

      unawaited(_maybeAskForRating(askNow: result.unknownCarbs.isEmpty));
    }

    if (result.unknownCarbs.isNotEmpty && mounted) {
      _handOffUnknownCarbs(result.unknownCarbs);
    }
  }

  /// Counts a lookup that logged food. Once enough have been counted, asks Apple
  /// for its rating popup a moment later — but only when the moment fits: not
  /// when this lookup just sent a food to Manual entry, and not when the app
  /// has left the foreground. A skipped ask isn't used up; the next lookup
  /// that fits asks instead. Logging never waits on this, and it never fails
  /// loudly: nothing the user did depends on it.
  Future<void> _maybeAskForRating({required bool askNow}) async {
    try {
      if (!await _ratingPrompt.recordLookup(DateTime.now()) || !askNow) return;
      await Future<void>.delayed(RatingPrompt.askDelay);
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      if (!mounted ||
          (lifecycle != null && lifecycle != AppLifecycleState.resumed)) {
        return;
      }
      await _ratingPrompt.ask(DateTime.now());
    } catch (e) {
      if (kDebugMode) debugPrint('Rating prompt failed: $e');
    }
  }

  /// The lookup had no reliable carb value for [names]. Rather than log a
  /// number nobody could source, switch to Manual entry with the first one
  /// filled in so the user types it. Manual entry is open to every user
  /// (PremiumService.isManualEntryEnabled); if that ever changes, this needs
  /// another way out.
  void _handOffUnknownCarbs(List<String> names) {
    setState(() {
      _isManualEntryMode = true;
      _carbsFieldFromHandoff = true;
      _foodController.text = names.first;
      _carbController.clear();
    });
    _carbFocusNode.requestFocus();

    final them = names.length == 1 ? 'it' : 'them';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
            "Couldn't find carbs for ${_listNames(names)} \u2014 enter $them manually."),
        backgroundColor: AppColors.honey.withValues(alpha: 0.9),
        duration: const Duration(seconds: 6),
      ),
    );
  }

  /// "fries", "fries and shake", "fries, shake and cake".
  static String _listNames(List<String> names) => names.length <= 1
      ? names.join()
      : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';

  void _addManualFood() {
    if (!_premiumService.isManualEntryEnabled) return;
    final name = _foodController.text.trim();
    final carbText = _carbController.text.trim();

    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Please enter a food name'),
          backgroundColor: AppColors.honey.withValues(alpha: 0.9),
          duration: const Duration(seconds: 2),
        ),
      );
      return;
    }

    final carbs = double.tryParse(carbText);
    if (carbs == null || carbs < 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Carbs must be a number (e.g., 45 or 45.5)'),
          backgroundColor: AppColors.honey.withValues(alpha: 0.9),
          duration: const Duration(seconds: 2),
        ),
      );
      return;
    }

    _dismissKeyboard();

    final item = FoodItem(name: name, carbs: carbs, isManualEntry: true);
    setState(() {
      foodItems.insert(0, item);
      _markArriving([item]);
      showingDailyTotal = false;
      _foodController.clear();
      _carbController.clear();
      // A food the lookup couldn't find is in; the next entry is a lookup
      // again. A carbs field the user opened with the link stays open.
      if (_carbsFieldFromHandoff) {
        _isManualEntryMode = false;
        _carbsFieldFromHandoff = false;
      }
      _invalidateFoodCaches();
    });
    unawaited(_recordRecent([item]));
    HapticFeedback.lightImpact();
    _saveData();
    _updateWidget();
    if (_premiumService.isHealthSyncEnabled) {
      _writeToHealthKit(item);
    }
  }

  void _showLookupLimitDialog() {
    final colorScheme = Theme.of(context).colorScheme;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: colorScheme.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            Icon(Icons.lock_clock_outlined, color: AppColors.terracotta, size: 22),
            const SizedBox(width: 10),
            const Expanded(child: Text('Daily Limit Reached')),
          ],
        ),
        content: Text(
          "You've used all ${_premiumService.dailyLookupLimit} free lookups for today.\n\n"
          "Subscribe to CarpeCarb for unlimited lookups every day. "
          "Manual entry is always available for free.",
          style: TextStyle(
            fontSize: 14,
            height: 1.55,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Not Now'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              setState(() => _settingsInitialTab = 3);
              _switchToPage(1);
            },
            style: TextButton.styleFrom(foregroundColor: AppColors.sage),
            child: const Text('View Plans'),
          ),
        ],
      ),
    );
  }

  /// From the TODAY header's ⋯ menu. Asks first; after Clear, offers Undo.
  void _confirmClearToday() {
    if (foodItems.isEmpty) return;
    final count = foodItems.length;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Clear today's log?"),
        content: Text(count == 1
            ? 'This food will be removed from today and from Apple Health.'
            : 'All $count foods will be removed from today and from Apple Health.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              final (:cleared, :healthDeleted) = _resetTotal();
              final day = _todayString();
              _lastClear =
                  (cleared: cleared, healthDeleted: healthDeleted, day: day);
              ScaffoldMessenger.of(context).hideCurrentSnackBar();
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: const Text("Today's log cleared"),
                  duration: const Duration(seconds: 6),
                  persist: snackBarPersists(context),
                  action: SnackBarAction(
                    label: 'Undo',
                    textColor: Colors.white,
                    onPressed: () =>
                        _undoClearToday(cleared, healthDeleted, day),
                  ),
                ),
              );
            },
            style: TextButton.styleFrom(foregroundColor: AppColors.terracotta),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
  }

  /// Puts back what a clear removed, on the same day only: list, iCloud,
  /// widget, and Apple Health once that clear's deletes have finished.
  /// The foods come back as fresh copies and the old ids stay marked deleted:
  /// the other device may already have merged those markers, and they merge
  /// as a union, so the old ids would be deleted again on the next sync.
  /// [healthDeleted] is this clear's own: the ids whose Health delete worked.
  Future<void> _undoClearToday(List<FoodItem> cleared,
      Future<Set<String>> healthDeleted, String day) async {
    if (!mounted || !undoApplies(clearedOn: day, today: _todayString())) return;
    // Each copy's id, with the id of the food it stands in for.
    final originalIds = <String, String>{};
    final back = <FoodItem>[];
    for (final food in restoreCleared(foodItems, cleared)) {
      final copy = food.withNewId();
      originalIds[copy.id] = food.id;
      back.add(copy);
    }
    if (back.isEmpty) return;
    setState(() {
      foodItems.addAll(back);
      _markArriving(back);
      _invalidateFoodCaches();
    });
    await _saveData();
    await _updateWidget();
    // A restored sample shares its millisecond window with the deleted one,
    // so a delete that finished after the write would remove it again.
    final deleted = await healthDeleted;
    if (!mounted) return;
    for (final copy in back) {
      // Only where the delete worked (otherwise the original sample is still
      // in Health, and a write would double it), and only for a copy still
      // listed: one deleted meanwhile mustn't come back in Health.
      if (deleted.contains(originalIds[copy.id]) &&
          foodItems.any((f) => f.id == copy.id)) {
        _writeToHealthKit(copy);
      }
    }
  }

  // Test hooks — allow tests to drive state without relying on off-screen UI.
  void resetTotalForTest() => _resetTotal();
  @visibleForTesting
  Future<void> undoClearTodayForTest() async {
    final last = _lastClear;
    if (last != null) {
      await _undoClearToday(last.cleared, last.healthDeleted, last.day);
    }
  }
  void addSavedFoodForTest(FoodItem item) => _addSavedFood(item);
  Future<void> applyLookupResultForTest(LookupResult result) =>
      _applyLookupResult(result);
  void switchToSettingsForTest() => _switchToPage(1);
  @visibleForTesting
  void updateFoodItemForTest(FoodItem old, FoodItem updated) =>
      _updateFoodItem(old, updated);

  /// Opens the time picker for the details dialog. A test replaces it to
  /// pick a time without driving the Material picker.
  @visibleForTesting
  Future<TimeOfDay?> Function(BuildContext context, TimeOfDay initial) pickTime =
      (context, initial) => showTimePicker(context: context, initialTime: initial);

  /// Empties today: list, widget, iCloud (delete markers) and Apple Health.
  /// Returns, for this clear's Undo, what it cleared and the ids whose Health
  /// delete worked, once all of them have finished.
  ({List<FoodItem> cleared, Future<Set<String>> healthDeleted}) _resetTotal() {
    final snapshot = List<FoodItem>.from(foodItems);
    setState(() {
      foodItems.clear();
      _invalidateFoodCaches();
    });
    final Future<Set<String>> healthDeleted;
    if (_premiumService.isHealthSyncEnabled) {
      healthDeleted = Future.wait([
        for (final item in snapshot)
          _healthKitService.deleteFoodItem(item).then((ok) => ok ? item.id : null),
      ]).then((ids) {
        final deleted = ids.whereType<String>().toSet();
        _reportHealthResult(deleted.length == snapshot.length);
        return deleted;
      });
    } else {
      healthDeleted = Future.value(<String>{});
    }
    _saveAfterDeleting(snapshot.map((item) => item.id).toList());
    _updateWidget();
    return (cleared: snapshot, healthDeleted: healthDeleted);
  }

  /// Records [ids] as deleted today, then saves and pushes. The marker has to
  /// be written before the push so the payload carries it; without it the
  /// other device's copy of the item merges straight back in.
  Future<void> _saveAfterDeleting(List<String> ids) async {
    await _syncStore.recordItemsDeleted(ids);
    await _saveData();
  }

  /// Replaces a logged food with its edited version: list, total, widget,
  /// iCloud and Apple Health all follow.
  void _updateFoodItem(FoodItem old, FoodItem updated) {
    final index = foodItems.indexWhere((f) => f.id == old.id);
    // Gone already if the list changed while the dialog was open.
    if (index == -1) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('This food was deleted on another device.'),
          duration: Duration(seconds: 4),
        ),
      );
      return;
    }
    // An iCloud merge brought in a newer edit while the dialog was open;
    // `updated` was built from the stale copy and would overwrite it.
    if (foodItems[index].updatedAt != old.updatedAt) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('This food changed on another device. Open it again to edit.'),
          duration: Duration(seconds: 4),
        ),
      );
      return;
    }
    setState(() {
      foodItems[index] = updated;
      _invalidateFoodCaches();
    });
    // The chip this food made follows the edit. Only an existing entry is
    // updated, so a recent the user removed stays removed.
    unawaited(_recentFoods
        .updateSource(updated)
        .then((_) => _reloadQuickLog())
        .catchError((Object e) {
      if (kDebugMode) debugPrint('Updating a recent food failed: $e');
    }));
    _saveData();
    _updateWidget();
    if (_premiumService.isHealthSyncEnabled) {
      _healthKitService.replaceFoodItem(old, updated).then(_reportHealthResult);
    }
    if (mounted) {
      // "Moved to" only when it moved; a new serving with the same carbs is
      // just "Updated".
      final String message;
      if (updated.carbs != old.carbs) {
        message = 'Updated to ${updated.carbs.toStringAsFixed(1)} g';
      } else if (updated.loggedAt != old.loggedAt || updated.category != old.category) {
        message = 'Moved to ${updated.category.label}, ${formatTime(updated.loggedAt)}';
      } else {
        message = 'Updated';
      }
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  /// Deletes the food at [index] in [foodItems]. Kept for tests; the UI
  /// deletes by id.
  void removeItem(int index) => removeItemById(foodItems[index].id);

  /// Deletes a food from today: list, total, widget, iCloud (a delete marker,
  /// so the other device's copy doesn't merge back) and Apple Health.
  /// [showUndo] is false when the deletion is itself an undo (a quick-add chip's).
  /// [forgetRecent] drops the recent-foods entry this food created.
  void removeItemById(String id, {bool showUndo = true, bool forgetRecent = true}) {
    final index = foodItems.indexWhere((f) => f.id == id);
    // Gone already if the list changed under the caller.
    if (index == -1) return;
    final removedItem = foodItems[index];
    setState(() {
      foodItems.removeAt(index);
      _invalidateFoodCaches();
    });
    _saveAfterDeleting([removedItem.id]);
    if (forgetRecent) {
      unawaited(_recentFoods
          .removeSource(removedItem.id)
          .then((_) => _reloadQuickLog())
          .catchError((Object e) {
        if (kDebugMode) debugPrint('Forgetting a recent food failed: $e');
      }));
    }
    _updateWidget();
    // Whether the food left Health, for Undo.
    final healthDeleted = _premiumService.isHealthSyncEnabled
        ? _deleteFromHealthKit(removedItem)
        : Future.value(false);

    if (!showUndo || !mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('${removedItem.name} removed'),
        duration: const Duration(seconds: 4),
        persist: snackBarPersists(context),
        action: SnackBarAction(
          label: 'Undo',
          textColor: Colors.white,
          onPressed: () async {
            // A merge may have brought the food back while this was showing.
            if (foodItems.any((f) => f.id == removedItem.id)) return;
            // A fresh copy, as Clear's Undo puts back: the delete marker
            // stays, since the other device may already have it.
            final copy = removedItem.withNewId();
            setState(() {
              foodItems.insert(index.clamp(0, foodItems.length), copy);
              _markArriving([copy]);
              _invalidateFoodCaches();
            });
            _saveData();
            _updateWidget();
            // Back in Health only once the delete has finished, as Clear's
            // Undo does: the copy shares the deleted sample's millisecond, so
            // a later delete would remove it. Not at all if the delete failed
            // (a write would double the sample still there), or if the copy
            // was deleted meanwhile.
            if (!await healthDeleted || !mounted) return;
            if (foodItems.any((f) => f.id == copy.id)) _writeToHealthKit(copy);
          },
        ),
      ),
    );
  }

  Future<void> _showFoodDetails(FoodItem item) async {
    final recognizers = <TapGestureRecognizer>[];
    ServingInfo? draft = item.serving;
    DateTime draftTime = item.loggedAt;
    FoodCategory draftMeal = item.category;
    // Once the meal is picked by hand, it no longer follows the time. Every
    // way a food is logged sets its meal from its time, so a meal that doesn't
    // match was picked by hand already, in an earlier edit or as Drink.
    var mealPicked = item.category != FoodCategory.fromTime(item.loggedAt);
    String? timeError;
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.3),
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          // Each build appends a recognizer per citation; drop the last build's.
          for (final r in recognizers) {
            r.dispose();
          }
          recognizers.clear();
          final servingChanged = draft != null && draft != item.serving;
          final changed = servingChanged ||
              draftTime != item.loggedAt ||
              draftMeal != item.category;
          // For display only; Update builds the copy it saves.
          final shown = changed
              ? item.edited(
                  serving: servingChanged ? draft : null,
                  loggedAt: draftTime,
                  category: draftMeal,
                  now: DateTime.now().toUtc(),
                )
              : item;
          final showMacros = _premiumService.isMacrosEnabled && shown.hasMacros;
          return AlertDialog(
            backgroundColor:
                Theme.of(context).colorScheme.surface.withValues(alpha: 0.92),
            title: Text(item.name),
            content: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  TimeMealRow(
                    time: draftTime,
                    meal: draftMeal,
                    error: timeError,
                    onPickTime: () async {
                      final picked = await pickTime(
                          context, TimeOfDay.fromDateTime(draftTime));
                      // The dialog may have closed while the picker was up.
                      if (!context.mounted) return;
                      if (picked == null) return;
                      final now = DateTime.now();
                      final resolved =
                          resolvePickedTime(picked, now: now, resetHour: resetHour);
                      if (resolved == null) {
                        const refused = 'Pick a time from today, up to now';
                        setDialogState(() => timeError = refused);
                        SemanticsService.sendAnnouncement(
                            View.of(context), refused, TextDirection.ltr);
                        return;
                      }
                      // The picker gives a whole minute, but Apple Health tells
                      // foods apart by the millisecond each starts in
                      // (healthDeleteWindow). The food keeps its own seconds,
                      // so two foods moved to one minute stay apart, and its
                      // own minute gives back its exact time.
                      final logged = item.loggedAt;
                      final DateTime next;
                      if (resolved.hour == logged.hour &&
                          resolved.minute == logged.minute &&
                          dayKey(resolved, resetHour) == dayKey(logged, resetHour)) {
                        next = logged;
                      } else {
                        final kept = resolved.add(Duration(
                            seconds: logged.second,
                            milliseconds: logged.millisecond,
                            microseconds: logged.microsecond));
                        next = kept.isAfter(now) ? now : kept;
                      }
                      if (next == draftTime) {
                        setDialogState(() => timeError = null);
                        return;
                      }
                      setDialogState(() {
                        timeError = null;
                        draftTime = next;
                        if (!mealPicked) draftMeal = FoodCategory.fromTime(next);
                      });
                      SemanticsService.sendAnnouncement(View.of(context),
                          '${draftMeal.label}, ${formatTime(draftTime)}', TextDirection.ltr);
                    },
                    onMealChanged: (meal) {
                      setDialogState(() {
                        mealPicked = true;
                        draftMeal = meal;
                      });
                      SemanticsService.sendAnnouncement(View.of(context),
                          '${meal.label}, ${formatTime(draftTime)}', TextDirection.ltr);
                    },
                  ),
                  const SizedBox(height: 8),
                  if (draft != null) ...[
                    ServingPicker(
                      value: draft!,
                      onChanged: (next) {
                        setDialogState(() => draft = next);
                        SemanticsService.sendAnnouncement(
                          View.of(context),
                          '${spokenGrams(next.nutrients().carbs)} of carbs',
                          TextDirection.ltr,
                        );
                      },
                    ),
                    Text(
                      '${shown.carbs.toStringAsFixed(1)} g carbs',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    if (servingChanged)
                      Text(
                        'was ${item.carbs.toStringAsFixed(1)} g',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: Theme.of(context).colorScheme.onSurfaceVariant,
                            ),
                      ),
                    const SizedBox(height: 12),
                  ],
                  if (showMacros) ...[
                    _buildMacroGrid(shown, context),
                    const SizedBox(height: 16),
                  ],
                  RichText(
                    text: _buildDetailsTextSpan(
                      item.details ?? 'No details available for this item.',
                      item.citations,
                      baseColor: Theme.of(context).colorScheme.onSurface,
                      recognizers: recognizers,
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              if (changed)
                TextButton(
                  onPressed: () {
                    Navigator.pop(context);
                    // Stamped now, not when the dialog last drew. The time
                    // also gets a millisecond no other food starts in, or a
                    // Health delete for one would take both.
                    _updateFoodItem(
                      item,
                      item.edited(
                        serving: servingChanged ? draft : null,
                        loggedAt: uniqueMillisecond(draftTime, [
                          for (final other in foodItems)
                            if (other.id != item.id) other.loggedAt,
                        ]),
                        category: draftMeal,
                        now: DateTime.now().toUtc(),
                      ),
                    );
                  },
                  child: const Text('Update'),
                ),
              // The same two actions the row offers by swipe, for anyone who can't
              // swipe — with or without VoiceOver.
              // Saves the logged copy, so not while a different serving is pending.
              if (!changed)
                TextButton(
                  onPressed: () {
                    Navigator.pop(context);
                    _saveToSavedFoods(item);
                  },
                  child: const Text('Add to Saved'),
                ),
              TextButton(
                onPressed: () {
                  Navigator.pop(context);
                  // Does nothing if the list changed while the dialog was open
                  // and the food is already gone.
                  removeItemById(item.id);
                },
                style: TextButton.styleFrom(foregroundColor: AppColors.terracotta),
                child: const Text('Delete'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Close'),
              ),
            ],
          );
        },
      ),
    );
    for (final r in recognizers) {
      r.dispose();
    }
  }

  Widget _buildMacroGrid(FoodItem item, BuildContext context) {
    final tiles = <_MacroTile>[
      _MacroTile('Carbs', item.carbs, 'g'),
      if (item.protein != null) _MacroTile('Protein', item.protein!, 'g'),
      if (item.fat != null) _MacroTile('Fat', item.fat!, 'g'),
      if (item.fiber != null) _MacroTile('Fiber', item.fiber!, 'g'),
      if (item.calories != null) _MacroTile('Calories', item.calories!, 'kcal'),
    ];
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: tiles.map((t) {
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: AppColors.sage.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            children: [
              Text(
                '${t.value.toStringAsFixed(t.unit == 'kcal' ? 0 : 1)}${t.unit}',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
              ),
              Text(
                t.label,
                style: TextStyle(
                  fontSize: 11,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }

  /// Tracks Apple Health sync status, telling the user only on the first
  /// failure (OK → failed) so batch writes don't stack snackbars.
  void _reportHealthResult(bool success) {
    if (!mounted) return;
    if (!success) {
      final wasOk = !_healthKitSyncError;
      setState(() => _healthKitSyncError = true);
      if (wasOk) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Health sync failed — check permissions in Settings'),
            backgroundColor: AppColors.terracotta.withValues(alpha: 0.9),
            duration: const Duration(seconds: 4),
            persist: snackBarPersists(context),
            action: SnackBarAction(
              label: 'Settings',
              textColor: Colors.white,
              onPressed: () => setState(() => _currentPage = 1),
            ),
          ),
        );
      }
    } else if (_healthKitSyncError) {
      setState(() => _healthKitSyncError = false);
    }
  }

  /// Writes a food item to HealthKit and tracks sync status.
  void _writeToHealthKit(FoodItem item) {
    _healthKitService.writeFoodItem(item).then(_reportHealthResult);
  }

  /// Deletes a food item from HealthKit and tracks sync status. Answers
  /// whether the delete worked.
  Future<bool> _deleteFromHealthKit(FoodItem item) {
    final deleted = _healthKitService.deleteFoodItem(item);
    deleted.then(_reportHealthResult);
    return deleted;
  }

  /// Pushes [payload] to iCloud and tracks sync state for the UI indicator.
  /// Returns true if the push succeeded (mirrors [CloudSyncService.pushToCloud]).
  Future<bool> _pushToCloud(Map<String, dynamic> payload) async {
    if (!mounted) return false;
    setState(() => _cloudSyncState = _CloudSyncState.syncing);
    final pushed = await _cloudSyncService.pushToCloud(payload);
    if (!mounted) return pushed;
    if (pushed) {
      setState(() => _cloudSyncState = _CloudSyncState.synced);
      Future.delayed(const Duration(seconds: 2), () {
        if (mounted && _cloudSyncState == _CloudSyncState.synced) {
          setState(() => _cloudSyncState = _CloudSyncState.idle);
        }
      });
    } else {
      setState(() => _cloudSyncState = _CloudSyncState.error);
    }
    return pushed;
  }

  /// Validates and opens a citation URL.
  /// Only http/https URLs are permitted; anything else (or a parse failure)
  /// shows a brief error message instead of crashing or opening an unsafe URI.
  Future<void> _launchCitationUrl(String raw) async {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not open citation link.'),
            duration: Duration(seconds: 2),
          ),
        );
      }
      return;
    }
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not open citation link.'),
            duration: Duration(seconds: 2),
          ),
        );
      }
    }
  }

  /// Builds a TextSpan that renders [N] citation references as tappable links.
  /// Pass a [recognizers] list to collect created recognizers for later disposal.
  TextSpan _buildDetailsTextSpan(String text, List<String> citations,
      {required Color baseColor, List<TapGestureRecognizer>? recognizers}) {
    final spans = <InlineSpan>[];
    final citationPattern = RegExp(r'\[(\d+)\]');
    var lastEnd = 0;

    for (final match in citationPattern.allMatches(text)) {
      // Add plain text before this citation
      if (match.start > lastEnd) {
        spans.add(TextSpan(
          text: text.substring(lastEnd, match.start),
        ));
      }

      final refNumber = int.tryParse(match.group(1)!) ?? 0;
      final citationIndex = refNumber - 1;
      final hasUrl = citationIndex >= 0 && citationIndex < citations.length;

      GestureRecognizer? recognizer;
      if (hasUrl) {
        final r = TapGestureRecognizer()
          ..onTap = () => _launchCitationUrl(citations[citationIndex]);
        recognizers?.add(r);
        recognizer = r;
      }

      spans.add(TextSpan(
        text: '[${match.group(1)}]',
        style: TextStyle(
          color: hasUrl ? AppColors.sage : AppColors.muted,
          fontWeight: hasUrl ? FontWeight.w600 : FontWeight.normal,
          decoration: hasUrl ? TextDecoration.underline : TextDecoration.none,
        ),
        recognizer: recognizer,
      ));

      lastEnd = match.end;
    }

    // Add remaining text after last citation
    if (lastEnd < text.length) {
      spans.add(TextSpan(text: text.substring(lastEnd)));
    }

    return TextSpan(
      style: TextStyle(
        fontSize: 15,
        color: baseColor,
        height: 1.5,
      ),
      children: spans,
    );
  }

  void _switchToPage(int page) {
    _dismissKeyboard();
    setState(() => _currentPage = page);
  }

  void _dismissKeyboard() {
    FocusManager.instance.primaryFocus?.unfocus();
  }

  void _focusNextHomeInput() {
    if (_isManualEntryMode && _premiumService.isManualEntryEnabled) {
      _carbFocusNode.requestFocus();
      return;
    }
    _dismissKeyboard();
    _addFood();
  }

  /// The link under the food field: show the carbs field to log a food
  /// yourself, or hide (and clear) it to look one up.
  void _toggleEntryMode() {
    setState(() {
      _isManualEntryMode = !_isManualEntryMode;
      _carbsFieldFromHandoff = false;
      if (!_isManualEntryMode) _carbController.clear();
    });
    if (_isManualEntryMode && _foodController.text.trim().isNotEmpty) {
      _carbFocusNode.requestFocus();
    } else {
      _foodFocusNode.requestFocus();
    }
  }

  /// A first-run example: fill the food field with it and leave the lookup
  /// to the user.
  void _useExample(String text) {
    // During a lookup, its result clears the field anyway; the example would
    // only vanish, and could look like it was what got looked up.
    if (isLoading) return;
    setState(() {
      _isManualEntryMode = false;
      _carbController.clear();
      _foodController.text = text;
      _foodController.selection = TextSelection.collapsed(offset: text.length);
    });
    _foodFocusNode.requestFocus();
  }

  Widget _homeKeyboardToolbarButton({
    required String label,
    required VoidCallback onPressed,
    bool isPrimary = false,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return TextButton(
      onPressed: () {
        HapticFeedback.lightImpact();
        onPressed();
      },
      style: TextButton.styleFrom(
        foregroundColor: isPrimary ? AppColors.sage : colorScheme.onSurface,
      ),
      child: Text(
        label,
        style: TextStyle(
          fontWeight: isPrimary ? FontWeight.w600 : FontWeight.w500,
        ),
      ),
    );
  }

  KeyboardActionsConfig _buildHomeKeyboardActionsConfig() {
    return KeyboardActionsConfig(
      keyboardActionsPlatform: KeyboardActionsPlatform.IOS,
      keyboardBarColor: Theme.of(context).colorScheme.surface,
      actions: [
        KeyboardActionsItem(
          focusNode: _foodFocusNode,
          toolbarButtons: [
            if (_isManualEntryMode && _premiumService.isManualEntryEnabled)
              (_) => _homeKeyboardToolbarButton(
                    label: 'Next',
                    onPressed: _focusNextHomeInput,
                  ),
            (_) => _homeKeyboardToolbarButton(
                  label: (_isManualEntryMode &&
                          _premiumService.isManualEntryEnabled)
                      ? 'Done'
                      : 'Add',
                  isPrimary: true,
                  onPressed: () {
                    _dismissKeyboard();
                    if (!_isManualEntryMode ||
                        !_premiumService.isManualEntryEnabled) {
                      _addFood();
                    }
                  },
                ),
          ],
        ),
        KeyboardActionsItem(
          focusNode: _carbFocusNode,
          toolbarButtons: [
            (_) => _homeKeyboardToolbarButton(
                  label: 'Previous',
                  onPressed: () => _foodFocusNode.requestFocus(),
                ),
            (_) => _homeKeyboardToolbarButton(
                  label: 'Add',
                  isPrimary: true,
                  onPressed: () {
                    _dismissKeyboard();
                    _addManualFood();
                  },
                ),
          ],
        ),
      ],
    );
  }

  Future<void> _applySettingsResult(SettingsResult result) async {
    setState(() {
      dailyCarbGoal = result.dailyCarbGoal;
      resetHour = result.resetHour;
      proteinGoal = result.proteinGoal;
      fatGoal = result.fatGoal;
      fiberGoal = result.fiberGoal;
      caloriesGoal = result.caloriesGoal;
    });
    // The day now ends at a different hour.
    _scheduleDayBoundary();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(StorageKeys.dailyResetHour, resetHour);
    // Stamp the change so these settings win over an older device's.
    await _syncStore.markSettingsChanged();
    await _saveData();
    await _updateWidget();
  }

  /// Called by SettingsPage after it has written the favourites and recorded
  /// the change, so the new list reaches the other device.
  Future<void> _onFavoritesChanged() async {
    await _reloadQuickLog();
    await _pushLocalState();
  }

  /// One food in today's list: swipe right to save it, left to delete it.
  Widget _buildTodayRow(FoodItem item) {
    return AppearOnce(
      key: ValueKey('row-${item.id}'),
      animate: _arrivingIds.contains(item.id),
      child: Dismissible(
        key: Key(item.id),
        direction: DismissDirection.horizontal,
        confirmDismiss: (direction) async {
          if (direction == DismissDirection.startToEnd) {
            HapticFeedback.lightImpact();
            await _saveToSavedFoods(item);
            return false;
          }
          HapticFeedback.mediumImpact();
          return true;
        },
        onDismissed: (_) => removeItemById(item.id),
        background: Container(
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.only(left: 16),
          decoration: BoxDecoration(
            color: AppColors.sage,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Icon(
            Icons.bookmark,
            size: 28,
            color: Colors.white,
          ),
        ),
        secondaryBackground: Container(
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: 16),
          decoration: BoxDecoration(
            color: AppColors.terracotta,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Icon(
            Icons.delete,
            size: 28,
            color: Colors.white,
          ),
        ),
        child: _buildFoodTile(item),
      ),
    );
  }

  /// One food as a row: name, time, serving and carbs.
  Widget _buildFoodTile(FoodItem item) {
    final serving = item.serving?.rowLabel();
    final spokenServingLabel = item.serving == null ? null : spokenServing(item.serving!);
    final time = formatTime(item.loggedAt);
    final source = foodSourceOf(item);
    return Semantics(
      // One stop that reads like a sentence. Without this the name, the time
      // and the number are three separate stops, and the number has no unit.
      label: foodRowLabel(
        name: item.name,
        carbs: item.carbs,
        time: time,
        source: source?.spoken,
        serving: spokenServingLabel,
      ),
      hint: 'Double tap for details',
      onTap: () => _showFoodDetails(item),
      // Deleting and saving are swipes, which VoiceOver can't reach: its own
      // swipes move between elements. These put both in the Actions rotor.
      customSemanticsActions: {
        // Deleted by id, not by a position captured at build time: a semantics
        // action can be dispatched against a config from before a rebuild — an
        // iCloud merge replacing `foodItems`, say — and by then an index would
        // point at a different food, or past the end. A food already gone is
        // ignored. Same call the details dialog's Delete uses.
        const CustomSemanticsAction(label: 'Delete'): () =>
            removeItemById(item.id),
        const CustomSemanticsAction(label: 'Add to Saved'): () =>
            _saveToSavedFoods(item),
      },
      excludeSemantics: true,
      child: FoodItemCard(
        name: item.name,
        subtitle: serving == null ? time : '$time · $serving',
        carbs: item.carbs,
        category: item.category,
        source: source,
        onLongPress: () => _showFoodDetails(item),
      ),
    );
  }

  Widget _buildMacroStrip(bool isDark) {
    final protein = _cachedTotalProtein;
    final fat = _cachedTotalFat;
    final fiber = _cachedTotalFiber;
    final calories = _cachedTotalCalories;

    Widget macroChip(
      String label,
      double value,
      Color color, {
      bool isCalories = false,
    }) {
      final unit = isCalories ? '' : 'g';

      return Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(
            vertical: 10,
            horizontal: 8,
          ),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            children: [
              Text(
                '${value.toStringAsFixed(0)}$unit',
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
                  color: Theme.of(context)
                      .colorScheme
                      .onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return GestureDetector(
      onTap: () {
        setState(() => _settingsInitialTab = 2);
        _switchToPage(1);
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(
          children: [
            macroChip(
              'Protein',
              protein,
              AppColors.sky,
            ),
            const SizedBox(width: 8),
            macroChip('Fat', fat, AppColors.honey),
            const SizedBox(width: 8),
            macroChip(
              'Fiber',
              fiber,
              AppColors.sage,
            ),
            const SizedBox(width: 8),
            macroChip(
              'Cal',
              calories,
              AppColors.terracotta,
              isCalories: true,
            ),
          ],
        ),
      ),
    );
  }

  FoodItem _addSavedFood(FoodItem saved) {
    // A new entry, logged now — not the stored favourite itself. Reusing it
    // would give two taps the same id and the same millisecond, and deleting
    // one would take the other out of Apple Health with it.
    final item = FoodItem(
      name: saved.name,
      carbs: saved.carbs,
      protein: saved.protein,
      fat: saved.fat,
      fiber: saved.fiber,
      calories: saved.calories,
      details: saved.details,
      citations: saved.citations,
      isManualEntry: saved.isManualEntry,
      serving: saved.serving,
    );
    setState(() {
      foodItems.insert(0, item);
      _markArriving([item]);
      showingDailyTotal = false;
      _invalidateFoodCaches();
    });
    // A chip or a saved food: known good, so deleting it keeps its chip.
    unawaited(_recordRecent([item], quickAdd: true));
    _saveData();
    _updateWidget();
    if (_premiumService.isHealthSyncEnabled) {
      _writeToHealthKit(item);
    }
    return item;
  }

  /// Pushes [RecipeInputScreen] and adds the returned [FoodItem] (if any) to
  /// the food list using the same path as a regular lookup.
  Future<void> _openRecipeScreen() async {
    final item = await Navigator.of(context).push<FoodItem?>(
      MaterialPageRoute(
        builder: (_) => RecipeInputScreen(
          premiumService: _premiumService,
        ),
      ),
    );
    if (!mounted || item == null) return;
    _addRecipeResult(item);
  }

  /// Chips tapped within the last second, by food name. A double tap is one
  /// serving, not two.
  final Map<String, Timer> _quickLogCooldowns = {};

  /// Logs a quick-add chip's food now, with no lookup, and offers Undo.
  void _quickLog(FoodItem food) {
    final key = food.name.trim().toLowerCase();
    if (_quickLogCooldowns.containsKey(key)) return;
    HapticFeedback.lightImpact();
    final item = _addSavedFood(food);
    _quickLogCooldowns[key] = Timer(
        const Duration(seconds: 1), () => _quickLogCooldowns.remove(key));
    SemanticsService.sendAnnouncement(
      View.of(context),
      quickLoggedAnnouncement(name: item.name, carbs: item.carbs),
      TextDirection.ltr,
    );
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Logged ${item.name} · ${item.carbs.toStringAsFixed(1)} g'),
        duration: const Duration(seconds: 4),
        persist: snackBarPersists(context),
        action: SnackBarAction(
          label: 'Undo',
          textColor: Colors.white,
          // A mis-tap, not a wrong food: keep it in the quick-add row.
          onPressed: () =>
              removeItemById(item.id, showUndo: false, forgetRecent: false),
        ),
      ),
    );
  }

  void _removeRecent(FoodItem food) {
    unawaited(_recentFoods
        .remove(food.name)
        .then((_) => _reloadQuickLog())
        .catchError((Object e) {
      if (kDebugMode) debugPrint('Removing a recent food failed: $e');
    }));
  }

  Future<void> _saveToSavedFoods(FoodItem item) async {
    final prefs = await SharedPreferences.getInstance();
    final savedJson = prefs.getString(StorageKeys.savedFoods);

    List<FoodItem> savedFoods = [];
    if (savedJson != null) {
      final List<dynamic> decoded = jsonDecode(savedJson);
      savedFoods = decoded.map((item) => FoodItem.fromJson(item)).toList();
    }

    // Check if item already exists
    final exists = savedFoods
        .any((food) => food.name.toLowerCase() == item.name.toLowerCase());

    if (!exists) {
      savedFoods.add(item);
      final encoded = jsonEncode(savedFoods.map((f) => f.toJson()).toList());
      await prefs.setString(StorageKeys.savedFoods, encoded);
      setState(() => _favoritesVersion++);
      unawaited(_reloadQuickLog());

      await _syncStore.recordFavoriteAdded(item.name);
      await _pushLocalState();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${item.name} added to Saved'),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } else {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${item.name} is already in Saved'),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    }
  }

  Widget _buildCloudSyncIndicator() {
    switch (_cloudSyncState) {
      // Icon-only status: without a label VoiceOver announces nothing, or
      // stops on an unnamed image.
      case _CloudSyncState.syncing:
        return Semantics(
          label: 'Syncing',
          child: SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(
              strokeWidth: 1.5,
              color: AppColors.sage,
            ),
          ),
        );
      case _CloudSyncState.synced:
        return Semantics(
          label: 'Synced',
          child: Icon(Icons.cloud_done, size: 16, color: AppColors.sage),
        );
      case _CloudSyncState.error:
        return Semantics(
          label: 'Sync failed',
          child: Tooltip(
            message: 'Cloud sync failed',
            child: Icon(Icons.cloud_off, size: 16, color: AppColors.terracotta),
          ),
        );
      case _CloudSyncState.idle:
        return const SizedBox.shrink();
    }
  }

  Widget _buildNavIcon({
    required int page,
    required Widget icon,
    required String tooltip,
  }) {
    final isActive = _currentPage == page;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // The icon is the only thing drawn, so the label has to be given. A
    // tooltip alone satisfies `labeledTapTargetGuideline` and the iOS engine
    // does fold it into the label, but nothing holds it there — and with the
    // label given, the tooltip has to leave the tree or it is spoken twice.
    return Semantics(
      label: tooltip,
      child: GestureDetector(
        onTap: () => _switchToPage(page),
        behavior: HitTestBehavior.opaque,
        child: Tooltip(
          message: tooltip,
          excludeFromSemantics: true,
          // 44x44 is the smallest hit area iOS asks for. At 40 these two were
          // the only controls in the app below that minimum. The circle itself
          // stays 40, but the wider box is a fixed-width child of a Row with a
          // Spacer, so it does move the header a little: the Home circle sits
          // 6pt left of where it used to, Settings 2pt left, and the taller row
          // drops the title and the content below it by a couple of points.
          // Measured and accepted — restoring the old pixels would mean three
          // compensating paddings that silently break the next time this row
          // changes.
          child: SizedBox(
            width: 44,
            height: 44,
            child: Center(
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isActive
                      ? (isDark ? AppColors.lightInk : AppColors.charcoal)
                      : Colors.transparent,
                ),
                child: Center(child: icon),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: SafeArea(
        child: Column(
          children: [
            // Shared AppBar
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 16, 0),
              child: Row(
                children: [
                  Text(
                    'CarpeCarb',
                    style: TextStyle(
                      fontSize: 25,
                      fontWeight: FontWeight.w500,
                      letterSpacing: 0.3,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                  const Spacer(),
                  if (Platform.isIOS && _premiumService.isCloudSyncEnabled)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: _buildCloudSyncIndicator(),
                    ),
                  if (Platform.isIOS &&
                      _premiumService.isHealthSyncEnabled &&
                      _healthKitSyncError)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Tooltip(
                        message: 'Health sync failed — check permissions',
                        child: GestureDetector(
                          onTap: () => setState(() => _currentPage = 1),
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: [
                              Icon(Icons.favorite,
                                  size: 18, color: AppColors.terracotta),
                              Positioned(
                                right: -2,
                                top: -2,
                                child: Container(
                                  width: 7,
                                  height: 7,
                                  decoration: BoxDecoration(
                                    color: AppColors.terracotta,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .surface,
                                      width: 1.5,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  _buildNavIcon(
                    page: 0,
                    icon: Icon(
                      Icons.restaurant,
                      size: 20,
                      color: _currentPage == 0
                          ? (isDark ? AppColors.darkBackground : Colors.white)
                          : Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                    tooltip: 'Home',
                  ),
                  const SizedBox(width: 8),
                  _buildNavIcon(
                    page: 1,
                    icon: Icon(
                      Icons.settings,
                      size: 20,
                      color: _currentPage == 1
                          ? (isDark ? AppColors.darkBackground : Colors.white)
                          : Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                    tooltip: 'Settings',
                  ),
                ],
              ),
            ),

            // Page content
            Expanded(
              child: _currentPage == 0
                  ? _buildHomePage(isDark)
                  : SettingsPage(
                      key: ValueKey(_settingsInitialTab),
                      syncStore: _syncStore,
                      favoritesVersion: _favoritesVersion,
                      dailyCarbGoal: dailyCarbGoal,
                      resetHour: resetHour,
                      foodItems: foodItems,
                      onAddFood: _addSavedFood,
                      healthKitService: _healthKitService,
                      onSettingsChanged: _applySettingsResult,
                      onFavoritesChanged: _onFavoritesChanged,
                      premiumService: _premiumService,
                      cloudSyncService: _cloudSyncService,
                      onCloudSyncEnabled: () async {
                        await _initCloudSync();
                        await _saveData();
                      },
                      initialTab: _settingsInitialTab,
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHomePage(bool isDark) {
    // Use cached totals for the build — avoids O(n) fold per access.
    final totalCarbs = _cachedTotalCarbs;

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      // Tapping anywhere dismisses the keyboard. Without this, VoiceOver saw
      // an unlabelled button the size of the whole screen.
      excludeFromSemantics: true,
      onTap: _dismissKeyboard,
      child: AnimatedPadding(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
        padding: EdgeInsets.only(
          left: 24.0,
          right: 24.0,
          top: 16.0,
          bottom: 24.0 + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: KeyboardActions(
          config: _buildHomeKeyboardActionsConfig(),
          child: SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Input Card (first so it's visible on launch)
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: isDark ? AppColors.darkSurface : Colors.white,
                    borderRadius: BorderRadius.circular(24),
                    boxShadow: [
                      BoxShadow(
                        color:
                            Colors.black.withValues(alpha: isDark ? 0.3 : 0.08),
                        blurRadius: 6,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Column(
                    children: [
                      if (_isManualEntryMode &&
                          _premiumService.isManualEntryEnabled)
                        // Manual mode: food name + carbs side by side
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _foodController,
                                focusNode: _foodFocusNode,
                                textInputAction: TextInputAction.next,
                                decoration: InputDecoration(
                                  hintText: 'Food name',
                                  hintStyle: TextStyle(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant
                                        .withValues(alpha: 0.5),
                                  ),
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 12,
                                  ),
                                ),
                                onSubmitted: (_) => _focusNextHomeInput(),
                                onTapOutside: (_) => _dismissKeyboard(),
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: 100,
                              child: TextField(
                                controller: _carbController,
                                focusNode: _carbFocusNode,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                        decimal: true),
                                textInputAction: TextInputAction.done,
                                decoration: InputDecoration(
                                  hintText: 'Carbs (g)',
                                  suffixText: 'g',
                                  hintStyle: TextStyle(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant
                                        .withValues(alpha: 0.5),
                                  ),
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 12,
                                  ),
                                ),
                                onSubmitted: (_) {
                                  _dismissKeyboard();
                                  _addManualFood();
                                },
                                onTapOutside: (_) => _dismissKeyboard(),
                              ),
                            ),
                          ],
                        )
                      else
                        // Lookup mode: single full-width food name field
                        TextField(
                          controller: _foodController,
                          focusNode: _foodFocusNode,
                          textInputAction: TextInputAction.done,
                          decoration: InputDecoration(
                            hintText: "What's on your plate?",
                            hintStyle: TextStyle(
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant
                                  .withValues(alpha: 0.5),
                            ),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 12,
                            ),
                          ),
                          onSubmitted: (_) => _focusNextHomeInput(),
                          onTapOutside: (_) => _dismissKeyboard(),
                        ),
                      if (_premiumService.isManualEntryEnabled) ...[
                        const SizedBox(height: 4),
                        EntryModeLink(
                          manual: _isManualEntryMode,
                          onPressed: _toggleEntryMode,
                        ),
                      ],
                      if (_quickChips.isNotEmpty) ...[
                        SizedBox(
                            height:
                                _premiumService.isManualEntryEnabled ? 4 : 8),
                        QuickLogChips(
                          chips: _quickChips,
                          onLog: _quickLog,
                          onRemoveRecent: _removeRecent,
                        ),
                      ],
                      const SizedBox(height: 12),
                      // Add button + Recipe button in a row
                      Row(
                        children: [
                          Expanded(
                            child: Container(
                              decoration: BoxDecoration(
                                gradient: AppColors.primaryGradient,
                                borderRadius: BorderRadius.circular(16),
                                boxShadow: [
                                  BoxShadow(
                                    color:
                                        AppColors.sage.withValues(alpha: 0.2),
                                    blurRadius: 8,
                                    offset: const Offset(0, 4),
                                  ),
                                ],
                              ),
                              child: ElevatedButton(
                                onPressed: isLoading
                                    ? null
                                    : ((_isManualEntryMode &&
                                            _premiumService
                                                .isManualEntryEnabled)
                                        ? _addManualFood
                                        : _addFood),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.transparent,
                                  shadowColor: Colors.transparent,
                                  padding: const EdgeInsets.symmetric(
                                      vertical: 14),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                ),
                                child: isLoading
                                    ? const Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          SizedBox(
                                            height: 20,
                                            width: 20,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: Colors.white,
                                            ),
                                          ),
                                          SizedBox(width: 10),
                                          Flexible(
                                            child: Text(
                                              'Looking up…',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 16,
                                                fontWeight: FontWeight.w500,
                                                color: Colors.white,
                                              ),
                                            ),
                                          ),
                                        ],
                                      )
                                    : Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          const Icon(Icons.add,
                                              size: 20, color: Colors.white),
                                          const SizedBox(width: 8),
                                          Text(
                                            _isManualEntryMode
                                                ? 'Add'
                                                : 'Add Food',
                                            style: const TextStyle(
                                              fontSize: 16,
                                              fontWeight: FontWeight.w500,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ],
                                      ),
                              ),
                            ),
                          ),
                          if (!isLoading) ...[
                            const SizedBox(width: 8),
                            SizedBox(
                              height: 48,
                              child: Semantics(
                                label: 'Recipe',
                                button: true,
                                excludeSemantics: true,
                                child: OutlinedButton(
                                  onPressed: _openRecipeScreen,
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
                                    textStyle: const TextStyle(fontSize: 13),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 12),
                                    side: BorderSide(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant
                                          .withValues(alpha: 0.3),
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(16),
                                    ),
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  child: const Icon(
                                      Icons.menu_book_outlined, size: 20),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (isLoading) ...[
                        const SizedBox(height: 10),
                        ValueListenableBuilder<int>(
                          valueListenable: _lookupSeconds,
                          builder: (_, seconds, __) =>
                              Semantics(
                            liveRegion: true,
                            child: Text(
                              lookupProgressMessage(
                                Duration(
                                  seconds: seconds,
                                ),
                              ),
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13,
                                color: lookupStatusColor(
                                  dark: isDark,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),

                const SizedBox(height: 16),

                // Total Carbs Card
                GestureDetector(
                  onTap: foodItems.isNotEmpty
                      ? () {
                          setState(() {
                            showingDailyTotal = !showingDailyTotal;
                          });
                          HapticFeedback.lightImpact();
                        }
                      : null,
                  onLongPress: () {
                    HapticFeedback.mediumImpact();
                    _switchToPage(1);
                  },
                  child: Container(
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: isDark
                          ? AppColors.darkSurface
                          : Colors.white,
                      borderRadius: BorderRadius.circular(24),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(
                              alpha: isDark ? 0.3 : 0.08),
                          blurRadius: 6,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Semantics(
                      label: showingDailyTotal ||
                              foodItems.isEmpty
                          ? "Today's total"
                          : foodItems.first.name,
                      value: showingDailyTotal ||
                              foodItems.isEmpty
                          ? carbProgressValue(
                              total: totalCarbs,
                              goal: dailyCarbGoal,
                            )
                          : '${spokenGrams(foodItems.first.carbs)}'
                              '. Today, '
                              '${carbProgressValue(total: totalCarbs, goal: dailyCarbGoal)}',
                      button: foodItems.isNotEmpty,
                      hint: foodItems.isNotEmpty
                          ? "Double tap to switch between "
                              "today's total and "
                              'the last food logged'
                          : null,
                      customSemanticsActions: {
                        const CustomSemanticsAction(
                          label: 'Open settings',
                        ): () {
                          HapticFeedback.mediumImpact();
                          _switchToPage(1);
                        },
                      },
                      excludeSemantics: true,
                      child: Column(
                        children: [
                          // "Today's Total" badge
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.sage
                                  .withValues(alpha: 0.1),
                              borderRadius:
                                  BorderRadius.circular(999),
                            ),
                            child: Text(
                              showingDailyTotal ||
                                      foodItems.isEmpty
                                  ? "Today's Total"
                                  : foodItems.first.name,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                                color: AppColors.sage,
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          // Large carb number
                          RichText(
                            text: TextSpan(
                              children: [
                                TextSpan(
                                  text: showingDailyTotal ||
                                          foodItems.isEmpty
                                      ? totalCarbs
                                          .toStringAsFixed(1)
                                      : foodItems.first.carbs
                                          .toStringAsFixed(1),
                                  style: TextStyle(
                                    fontSize: 48,
                                    fontWeight: FontWeight.w300,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurface,
                                  ),
                                ),
                                TextSpan(
                                  text: 'g',
                                  style: TextStyle(
                                    fontSize: 22,
                                    fontWeight: FontWeight.w300,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (dailyCarbGoal != null) ...[
                            const SizedBox(height: 6),
                            Text(
                              totalCarbs > dailyCarbGoal!
                                  ? '${(totalCarbs - dailyCarbGoal!).toStringAsFixed(0)}g over goal'
                                  : 'of ${dailyCarbGoal!.toStringAsFixed(0)}g daily goal',
                              style: TextStyle(
                                fontSize: 14,
                                color:
                                    totalCarbs > dailyCarbGoal!
                                        ? AppColors.terracotta
                                        : Theme.of(context)
                                            .colorScheme
                                            .onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 10),
                            // Linear progress bar
                            ClipRRect(
                              borderRadius:
                                  BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                value:
                                    (totalCarbs / dailyCarbGoal!)
                                        .clamp(0.0, 1.0),
                                minHeight: 8,
                                backgroundColor: isDark
                                    ? AppColors.darkBorderMedium
                                    : AppColors.progressTrack,
                                valueColor:
                                    AlwaysStoppedAnimation<
                                        Color>(
                                  totalCarbs > dailyCarbGoal!
                                      ? AppColors.terracotta
                                      : AppColors.sage,
                                ),
                              ),
                            ),
                          ],
                          // Macro strip inside the hero card
                          if (_premiumService.isMacrosEnabled &&
                              _cachedHasMacros) ...[
                            Padding(
                              padding:
                                  const EdgeInsets.only(top: 14),
                              child: Divider(
                                height: 1,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant
                                    .withValues(alpha: 0.12),
                              ),
                            ),
                            const SizedBox(height: 12),
                            _buildMacroStrip(isDark),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),

                const SizedBox(height: 16),

                // Food List Header
                if (foodItems.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Row(
                      children: [
                        // Green vertical bar
                        Container(
                          width: 4,
                          height: 20,
                          decoration: BoxDecoration(
                            color: AppColors.sage,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'TODAY',
                          style: TextStyle(
                            fontSize: 14,
                            letterSpacing: 1.5,
                            color: Theme.of(context).colorScheme.onSurface,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const Spacer(),
                        // Clearing the whole day is one item in a menu, not a
                        // button next to the list, and it can be undone.
                        // A real label for VoiceOver: the menu button only
                        // gives it a tooltip. The tooltip stays for a long press.
                        Semantics(
                          button: true,
                          label: 'Today options',
                          excludeSemantics: true,
                          onTap: () => _todayMenuKey.currentState?.showButtonMenu(),
                          child: PopupMenuButton<void>(
                            key: _todayMenuKey,
                            tooltip: 'Today options',
                            icon: Icon(
                              Icons.more_horiz,
                              color: Theme.of(context).colorScheme.onSurfaceVariant,
                            ),
                            itemBuilder: (context) => [
                              PopupMenuItem<void>(
                                onTap: _confirmClearToday,
                                child: const Text("Clear today's log…"),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                // Food List
                foodItems.isEmpty
                    ? ExamplePrompts(onPick: _useExample)
                    : AnimatedSize(
                        duration: const Duration(milliseconds: 300),
                        alignment: Alignment.topCenter,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final section in _cachedMealSections) ...[
                              MealSectionHeader(
                                key: ValueKey('meal-${section.id}'),
                                section: section,
                              ),
                              for (final item in section.items)
                                _buildTodayRow(item),
                            ],
                          ],
                        ),
                      ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _loadSavedDataToken++;
    _importSiriItemsToken++;
    WidgetsBinding.instance.removeObserver(this);
    _cloudSyncService.stopListening();
    _purchaseOutcomes?.cancel();
    _dayBoundaryTimer?.cancel();
    _lookupTicker?.cancel();
    _lookupSeconds.dispose();
    for (final cooldown in _quickLogCooldowns.values) {
      cooldown.cancel();
    }
    _foodController.dispose();
    _carbController.dispose();
    _foodFocusNode.dispose();
    _carbFocusNode.dispose();
    super.dispose();
  }
}

class _MacroTile {
  final String label;
  final double value;
  final String unit;
  const _MacroTile(this.label, this.value, this.unit);
}
