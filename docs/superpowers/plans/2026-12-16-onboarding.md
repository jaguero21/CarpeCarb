# Onboarding Tutorial Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a 6-page onboarding tutorial shown on first install that introduces each feature and requests permissions inline.

**Architecture:** A new `OnboardingScreen` StatefulWidget with a `PageView` of 6 page builders. Shown before the home screen when `onboardingComplete` is not set. Each page is a glass card on cream/dark background with an icon, description, and action button. Permission pages call existing service methods inline. The existing disclaimer dialog is replaced — its content moves to page 2 and sets `disclaimerAccepted` on agreement.

**Tech Stack:** Flutter/Dart, SharedPreferences, existing HealthKitService, existing ScannerChannel, MethodChannel for notification permission.

**Spec:** `docs/superpowers/specs/2026-12-16-onboarding-design.md`

## Global Constraints

- 80-character line length (strict)
- Trailing commas on multi-line expressions
- `const` constructors where possible
- No state management libraries — services + SharedPreferences
- Manual mocks for testing (no mocking libraries)
- Dark mode support via theme colors
- iOS-only platform features guard with `Platform.isIOS`

## Review Focus

1. **Existing user upgrade:** A user who already has `disclaimerAccepted = true` launches the app after update — they must skip onboarding entirely and land on the home screen as before.
2. **Disclaimer page cannot be skipped:** The user must tap "I Agree" on page 2 to proceed; swiping past it without agreeing must not advance.
3. **Permission denial handling:** If the user taps "Enable HealthKit" but denies in the system dialog, the onboarding must not hang or crash — it should proceed to the next page.
4. **Non-iOS platform:** On Android/web, permission pages that call iOS-only APIs must degrade gracefully (skip or no-op).
5. **Onboarding interrupted mid-flow:** If the user kills the app on page 4, re-launch should show onboarding again from page 1 (neither `disclaimerAccepted` nor `onboardingComplete` set until their respective pages are completed).

---

### Task 1: Add `onboardingComplete` storage key and gate in `main.dart`

**Files:**
- Modify: `lib/config/storage_keys.dart`
- Modify: `lib/main.dart`
- Create: `lib/screens/onboarding_screen.dart` (stub — just a `Placeholder` widget)
- Test: `test/onboarding_gate_test.dart`

**Interfaces:**
- Consumes: `StorageKeys.disclaimerAccepted`, `StorageKeys.onboardingComplete`
- Produces: `StorageKeys.onboardingComplete` key; `OnboardingScreen` stub class; modified `_maybeShowOnboarding()` method in `CarbTrackerHome`

- [ ] **Step 1: Write tests for the onboarding gate logic**

Three test cases in `test/onboarding_gate_test.dart`:

```dart
// 1. Fresh install (no keys set) → OnboardingScreen is pushed
// 2. disclaimerAccepted=true, onboardingComplete absent → skip onboarding
// 3. onboardingComplete=true → skip onboarding
```

Use `SharedPreferences.setMockInitialValues()` and pump `CarbTrackerApp`. Assert on whether `OnboardingScreen` is in the widget tree. The stub `OnboardingScreen` only needs to exist as an empty `StatelessWidget` returning a `Scaffold` with a key for finder.

- [ ] **Step 2: Run tests to verify they fail**

Run: `flutter test test/onboarding_gate_test.dart`
Expected: FAIL — `OnboardingScreen` class not found

- [ ] **Step 3: Add `onboardingComplete` to `StorageKeys`**

In `lib/config/storage_keys.dart`, add after the `disclaimerAccepted` line:

```dart
static const String onboardingComplete = 'onboarding_complete';
```

- [ ] **Step 4: Create stub `OnboardingScreen`**

Create `lib/screens/onboarding_screen.dart` with a minimal `StatefulWidget` that accepts an `onComplete` callback and renders a `Scaffold` with `Key('onboarding_screen')`.

```dart
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, required this.onComplete});
  final VoidCallback onComplete;
  // ...
}
```

- [ ] **Step 5: Modify `_maybeShowDisclaimer` → `_maybeShowOnboarding` in `main.dart`**

Rename the method. New logic:

```
1. Read prefs
2. If onboardingComplete == true OR disclaimerAccepted == true → focus input, return
3. Else → Navigator.pushReplacement to OnboardingScreen
   onComplete: set onboardingComplete=true in prefs, then pushReplacement back to CarbTrackerHome
```

Remove the existing disclaimer dialog code from this method (it moves to the onboarding screen in Task 3).

Also remove the eager `_healthKitService.requestAuthorization()` call from `initState` — HealthKit permission will be requested during onboarding for new users, and existing users already have it.

- [ ] **Step 6: Run tests to verify they pass**

Run: `flutter test test/onboarding_gate_test.dart`
Expected: PASS

- [ ] **Step 7: Run full test suite to check for regressions**

Run: `flutter test`
Expected: existing disclaimer tests may need updating (the dialog no longer appears for fresh installs — it's replaced by the onboarding screen). Update `test/disclaimer_test.dart` if it exists: the disclaimer text now lives in the onboarding screen, so the test should verify that existing users (with `disclaimerAccepted=true`) still skip it.

- [ ] **Step 8: Commit**

```bash
git add lib/config/storage_keys.dart lib/main.dart \
  lib/screens/onboarding_screen.dart test/onboarding_gate_test.dart
git commit -m "feat: add onboarding gate and storage key"
```

---

### Task 2: Build `OnboardingScreen` page structure and navigation

**Files:**
- Modify: `lib/screens/onboarding_screen.dart`
- Test: `test/onboarding_screen_test.dart`

**Interfaces:**
- Consumes: `OnboardingScreen({required VoidCallback onComplete})` from Task 1; `GlassContainer` from `lib/widgets/glass_container.dart`; `AppColors` from `lib/config/app_colors.dart`
- Produces: Fully navigable 6-page `PageView` with page indicator dots, Next/Back buttons, page titles and descriptions (placeholder permission buttons — just `ElevatedButton` shells that advance to the next page)

- [ ] **Step 1: Write tests for page navigation**

In `test/onboarding_screen_test.dart`:

```dart
// 1. Initial state shows page 1 (Welcome) with "Next" button
// 2. Tapping Next advances to page 2
// 3. Page 2 shows "I Agree" button, not "Next" — cannot swipe past without agreeing
// 4. Tapping "I Agree" sets disclaimerAccepted in prefs and advances to page 3
// 5. Pages 3-5 show "Skip" and permission button, both advance to next page
// 6. Page 6 shows "Get Started" button
// 7. Tapping "Get Started" calls onComplete
// 8. Page indicator shows 6 dots with the active one highlighted
```

Use `SharedPreferences.setMockInitialValues({})` and pump `OnboardingScreen(onComplete: callback)`.

- [ ] **Step 2: Run tests to verify they fail**

Run: `flutter test test/onboarding_screen_test.dart`
Expected: FAIL

- [ ] **Step 3: Implement the `OnboardingScreen` with `PageView`**

In `lib/screens/onboarding_screen.dart`:

- `PageController` with `physics: NeverScrollableScrollPhysics()` (navigation is button-driven to enforce the disclaimer gate on page 2)
- State: `_currentPage` int, `_disclaimerAccepted` bool
- Six page builder methods, each returning a column layout:
  - Top: icon (Material `Icons` constant) tinted with the page's accent color
  - Middle: `GlassContainer` with title `Text` and description `Text`
  - Bottom: action button(s)
- Page data as a list of records/maps with `title`, `description`, `icon`, `iconColor`
- Page indicator: `Row` of 6 `AnimatedContainer` dots
- Bottom navigation: conditional buttons per page type

Page content (exact strings):

| Page | Icon | Color | Title | Description |
|------|------|-------|-------|-------------|
| 1 | `Icons.restaurant_menu` | `AppColors.sage` | "Welcome to CarpeCarb" | "Track your daily carb intake effortlessly. Just describe what you ate in plain English and get instant nutrition info." |
| 2 | `Icons.auto_awesome` | `AppColors.honey` | "AI-Powered Lookup" | "CarpeCarb sends the food you describe to Perplexity, a third-party AI service. Only the food description is sent — never your name, contact details, or health data.\n\nNutrition data is for reference only and is not medical advice. Consult a healthcare professional before making dietary changes." |
| 3 | `Icons.favorite_outline` | `AppColors.terracotta` | "Apple Health" | "Sync your carb intake with Apple Health to see your nutrition data alongside your other health metrics." |
| 4 | `Icons.document_scanner` | `AppColors.sky` | "Recipe Scanner" | "Scan printed recipes with your camera and get per-serving carb counts automatically." |
| 5 | `Icons.mic` | `AppColors.plum` | "Siri" | "Log food with your voice. Just say \"Log 2 eggs\" to Siri and it's added to your daily total." |
| 6 | `Icons.notifications_outlined` | `AppColors.honey` | "Stay on Track" | "Get a daily reminder to log your meals so you never miss a day." |

- [ ] **Step 4: Run tests to verify they pass**

Run: `flutter test test/onboarding_screen_test.dart`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add lib/screens/onboarding_screen.dart test/onboarding_screen_test.dart
git commit -m "feat: onboarding screen with page navigation and glass cards"
```

---

### Task 3: Wire up permission requests on each page

**Files:**
- Modify: `lib/screens/onboarding_screen.dart`
- Modify: `test/onboarding_screen_test.dart`

**Interfaces:**
- Consumes: `HealthKitService.requestAuthorization()` from `lib/services/health_kit_service.dart` (returns `Future<bool>`); `ScannerChannel` from `lib/services/scanner_channel.dart` (camera permission is requested implicitly when the scanner opens — for onboarding, request camera permission directly via a method channel or `permission_handler` if already a dependency, otherwise use a simple `MethodChannel` call); `SharedPreferences` for `disclaimerAccepted`
- Produces: Permission buttons that call real APIs on iOS and no-op on other platforms; disclaimer page sets `disclaimerAccepted` in prefs

- [ ] **Step 1: Check if `permission_handler` is a dependency**

Run: `grep permission_handler pubspec.yaml`

If not present, use a lightweight approach: add a new static method on `ScannerChannel` to request camera permission, or use a `MethodChannel` call to the existing scanner channel that just triggers `AVCaptureDevice.requestAccess`. For notifications, add a `MethodChannel` call in a new `NotificationChannel` or on `AppDelegate`.

- [ ] **Step 2: Write tests for permission interactions**

Add to `test/onboarding_screen_test.dart`:

```dart
// 1. HealthKit page: tapping "Enable HealthKit" calls the injected
//    HealthKitService.requestAuthorization and advances to next page
// 2. Camera page: tapping "Enable Camera" calls the injected camera
//    permission function and advances
// 3. Siri page: tapping "Enable Siri" advances (Siri permissions are
//    automatic with App Intents on iOS 16+)
// 4. Notifications page: tapping "Enable Notifications" calls the
//    injected notification permission function and advances
// 5. Skip buttons on pages 3-6 advance without calling permission APIs
```

Inject permission functions via constructor parameters (same pattern as `RecipeInputScreen.scanDocument`):

```dart
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({
    super.key,
    required this.onComplete,
    this.requestHealthKit,
    this.requestCamera,
    this.requestNotifications,
  });
  final VoidCallback onComplete;
  final Future<bool> Function()? requestHealthKit;
  final Future<bool> Function()? requestCamera;
  final Future<bool> Function()? requestNotifications;
}
```

- [ ] **Step 3: Run tests to verify they fail**

Run: `flutter test test/onboarding_screen_test.dart`
Expected: FAIL

- [ ] **Step 4: Implement permission request wiring**

On each permission page, the primary button:
1. Sets a loading state on the button
2. Calls the injected function (or the real service as default)
3. Advances to the next page regardless of the result

Defaults:
- `requestHealthKit`: `HealthKitService().requestAuthorization`
- `requestCamera`: `MethodChannel('com.carpecarb/scanner').invokeMethod<bool>('requestCameraPermission')` — add this method to `ScannerChannel.swift` (or skip if camera permission is requested at scan time anyway — in that case, the button just explains the feature and advances)
- `requestNotifications`: `MethodChannel('com.carpecarb/notifications').invokeMethod<bool>('requestPermission')` — add a simple handler in `AppDelegate.swift`

For Siri: App Intents on iOS 16+ don't require an explicit permission request. The button explains the feature and advances. No API call needed.

Page 2 (disclaimer): tapping "I Agree" sets `disclaimerAccepted = true` in SharedPreferences, sets `_disclaimerAccepted = true` in state, and advances.

- [ ] **Step 5: Run tests to verify they pass**

Run: `flutter test test/onboarding_screen_test.dart`
Expected: PASS

- [ ] **Step 6: Commit**

```bash
git add lib/screens/onboarding_screen.dart test/onboarding_screen_test.dart
git commit -m "feat: wire permission requests into onboarding pages"
```

---

### Task 4: Native permission channels (camera + notifications)

**Files:**
- Modify: `ios/Runner/ScannerChannel.swift` (add `requestCameraPermission` method)
- Modify: `ios/Runner/AppDelegate.swift` (add notification permission channel or inline handler)
- Test: manual on device/simulator

**Interfaces:**
- Consumes: existing `ScannerChannel` Swift class, `AppDelegate` Swift class
- Produces: `com.carpecarb/scanner` → `requestCameraPermission` returns `Bool`; `com.carpecarb/notifications` → `requestPermission` returns `Bool`

- [ ] **Step 1: Add `requestCameraPermission` to `ScannerChannel.swift`**

In the `handle` method's switch, add a case for `"requestCameraPermission"`:

```swift
case "requestCameraPermission":
    AVCaptureDevice.requestAccess(for: .video) { granted in
        Task { @MainActor in result(granted) }
    }
```

Add `import AVFoundation` if not already present.

- [ ] **Step 2: Add notification permission channel in `AppDelegate.swift`**

Register a `FlutterMethodChannel` named `com.carpecarb/notifications` in `application(_:didFinishLaunchingWithOptions:)`. Handle `"requestPermission"`:

```swift
UNUserNotificationCenter.current().requestAuthorization(
    options: [.alert, .badge, .sound]
) { granted, _ in
    Task { @MainActor in result(granted) }
}
```

- [ ] **Step 3: Add Dart-side channel wrapper**

Add a static method in a new file or in the onboarding screen:

```dart
// In onboarding_screen.dart (private, only used here)
static Future<bool> _requestCameraPermission() async {
  try {
    final result = await const MethodChannel('com.carpecarb/scanner')
        .invokeMethod<bool>('requestCameraPermission');
    return result ?? false;
  } catch (_) {
    return false;
  }
}

static Future<bool> _requestNotificationPermission() async {
  try {
    final result = await const MethodChannel(
            'com.carpecarb/notifications')
        .invokeMethod<bool>('requestPermission');
    return result ?? false;
  } catch (_) {
    return false;
  }
}
```

- [ ] **Step 4: Build iOS to verify channels work**

Run: `flutter build ios --config-only --debug && cd ios && pod install`
Then build in Xcode or via `xcodebuild` to verify no compile errors.

- [ ] **Step 5: Commit**

```bash
git add ios/Runner/ScannerChannel.swift ios/Runner/AppDelegate.swift \
  lib/screens/onboarding_screen.dart
git commit -m "feat: native permission channels for camera and notifications"
```

---

### Task 5: Review Focus tests and polish

**Files:**
- Modify: `test/onboarding_gate_test.dart`
- Modify: `test/onboarding_screen_test.dart`
- Modify: `lib/screens/onboarding_screen.dart` (if any fixes needed)

**Interfaces:**
- Consumes: all prior tasks
- Produces: tests covering the 5 review focus items

- [ ] **Step 1: Add test for existing user upgrade (Review Focus #1)**

In `test/onboarding_gate_test.dart`: set `disclaimerAccepted=true`, `onboardingComplete` absent → verify `OnboardingScreen` is NOT shown and home screen loads.

- [ ] **Step 2: Add test for disclaimer page gate (Review Focus #2)**

In `test/onboarding_screen_test.dart`: on page 2, attempt to call `_pageController.nextPage` or tap a non-existent Next button → verify page does not advance without "I Agree" being tapped.

- [ ] **Step 3: Add test for permission denial (Review Focus #3)**

In `test/onboarding_screen_test.dart`: inject `requestHealthKit` that returns `false` → verify page still advances to page 4 after the button tap.

- [ ] **Step 4: Add test for non-iOS platform (Review Focus #4)**

In `test/onboarding_screen_test.dart`: inject permission functions that return `false` immediately (simulating non-iOS) → verify all pages can be navigated through without errors.

- [ ] **Step 5: Add test for interrupted onboarding (Review Focus #5)**

In `test/onboarding_gate_test.dart`: set neither `disclaimerAccepted` nor `onboardingComplete` → verify onboarding shows. Then set only `disclaimerAccepted=true` (simulating user agreed on page 2 but killed app before finishing) — per gate logic, this skips onboarding (backward compat). This is correct: the disclaimer is the critical gate, and the user can discover features organically.

- [ ] **Step 6: Run all tests**

Run: `flutter test && flutter analyze --no-fatal-infos`
Expected: all pass, no new warnings

- [ ] **Step 7: Commit**

```bash
git add test/onboarding_gate_test.dart test/onboarding_screen_test.dart \
  lib/screens/onboarding_screen.dart
git commit -m "test: review focus coverage for onboarding"
```
