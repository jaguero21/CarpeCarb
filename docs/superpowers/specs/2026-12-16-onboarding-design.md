# Onboarding Tutorial Design

## Intent

New users land on the home screen with no introduction to what CarpeCarb
does or how to use it. The only first-launch gate is a disclaimer dialog.
This onboarding replaces that dialog with a 6-page walkthrough that
introduces each feature and requests permissions inline, so users
understand what they're granting and why.

## Goals

- Teach new users the core features before they reach the home screen
- Collect permissions (HealthKit, camera, Siri, notifications) with
  context about why each is needed
- Fold the existing AI disclaimer into the flow so there's one fewer
  popup
- Feel native to the app's warm, frosted-glass aesthetic

## Non-Goals

- Showing onboarding to existing users (gate on `disclaimerAccepted`
  already being true)
- Making onboarding re-playable from settings (can add later)
- Animated illustrations or Lottie — static icons only

## Anti-Goals

- Blocking users who decline optional permissions — only the disclaimer
  page (AI consent) is mandatory
- Adding a dependency on a carousel/intro package — PageView is enough

## Approaches

### A. Standalone onboarding screen (chosen)

A new `OnboardingScreen` widget with a `PageView` of 6 pages. Shown
before the home screen on first install. Sets `disclaimerAccepted` and
`onboardingComplete` in SharedPreferences, then navigates to the home
screen with replacement.

- Pro: clean separation, testable, no changes to main.dart's widget tree
- Pro: each page is a simple stateless builder
- Con: one new file

### B. Overlay on home screen

Show onboarding as a modal/overlay on top of the existing home screen.

- Pro: home screen loads in the background
- Con: complex z-ordering, harder to test, permission dialogs fight with
  the overlay

### C. Coach marks on the home screen

Highlight individual UI elements with tooltips.

- Con: requires the home screen to be fully laid out first
- Con: doesn't work for features that aren't visible (Siri, HealthKit)

Approach A is the cleanest.

## Design

### Pages

| # | Title | Content | Action |
|---|-------|---------|--------|
| 1 | Welcome | App icon, "CarpeCarb", tagline | Next / swipe |
| 2 | AI-Powered Lookup | How natural language search works + disclaimer text | "I Agree" (required) |
| 3 | Apple Health | Sync carbs to Health app | "Enable HealthKit" / Skip |
| 4 | Recipe Scanner | Scan recipes from paper or photos | "Enable Camera" / Skip |
| 5 | Siri | Voice logging ("Log 2 eggs") | "Enable Siri" / Skip |
| 6 | Notifications | Daily reminders | "Enable Notifications" / Skip |

Final page shows "Get Started" instead of Next.

### Visual style

- Background: `AppColors.cream` (light) / `AppColors.darkBackground`
  (dark)
- Each page: large SF Symbol or Material icon at top (tinted with the
  feature's accent color), frosted-glass card below with title +
  description + action button
- Page indicator: dot row at bottom, active dot uses `AppColors.sage`
- Action buttons: sage gradient for primary ("I Agree", "Get Started"),
  outlined for permission requests, text button for "Skip"
- Dark mode supported via theme colors

### Storage

- New key `onboardingComplete` in `StorageKeys`
- Page 2 sets `disclaimerAccepted = true` (existing key)
- Final page sets `onboardingComplete = true`

### Navigation

- `main.dart` checks `onboardingComplete` in `_maybeShowDisclaimer`
  (renamed to `_maybeShowOnboarding`). If false, pushes
  `OnboardingScreen` as a replacement route. If true, proceeds as today.
- Existing users who already have `disclaimerAccepted = true` skip
  onboarding entirely (backward compatible).

### Permissions

Each permission page calls the platform API inline:
- HealthKit: existing `HealthKitService.requestAuthorization()`
- Camera: `Permission.camera.request()` (already available via the
  scanner channel, or use the native dialog)
- Siri: `SFSpeechRecognizer.requestAuthorization()` or App Intents
  (Siri permission is automatic with App Intents on iOS 16+, so this
  page may just explain the feature)
- Notifications: `UNUserNotificationCenter.requestAuthorization()`

If the user taps "Skip", the permission isn't requested and they move
to the next page. The app handles missing permissions gracefully at
point of use (existing behavior).

### File

`lib/screens/onboarding_screen.dart` — single new file.

## Verification

- `flutter test test/onboarding_screen_test.dart` — new test file
- `flutter analyze --no-fatal-infos` — no new warnings
- Manual: delete app, reinstall, verify onboarding appears, grant/skip
  permissions, verify home screen loads with disclaimer already accepted
- Manual: existing install with `disclaimerAccepted = true` skips
  onboarding
