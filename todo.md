# Beta Release TODO

- [ ] Deploy Firebase Cloud Functions (`analyzeRecipe`, `getMultipleCarbCounts`)
- [ ] Merge `feat/recipe-weight-search` into `main`
- [ ] Bump version/build number in pubspec.yaml
- [ ] Build release archive in Xcode
- [ ] Upload to App Store Connect
- [ ] Add to TestFlight beta group
- [ ] Reset test user lookup quotas if needed

# Bugs

- [ ] Sandbox subscriber hitting free tier's 4 daily lookup limit
  - Premium entitlement check fails for sandbox StoreKit accounts
  - Likely cause: sandbox subscriptions expire every 5 min; if the
    Apple refresh call fails, the user lapses to free tier
  - Check `entitlements.js` — verify `expiresDate` is stored correctly
    in `recordTransaction()` and that `fetchSubscriptionStatus()` works
    with the sandbox environment string
  - Repro: subscribe in sandbox, wait for renewal, make a lookup
- [ ] Revisit OCR cleanup prompt quality
  - AI cleanup working but still minor errors: ingredients on same line
    ("1 lb ground beef 2 eggs"), instruction lines mixed with ingredients
    ("330° 1 hr.", "check"), quantities like "1 stale" missing unit
  - Test with more handwritten recipes and tune the `cleanOcr.js` prompt
  - Consider separating ingredients onto individual lines

# Code Review Findings (2026-12-18)

## Critical

- [x] Fix 3 failing Dart tests (5bb682d)

## Important

- [ ] `main.dart` is ~2900 lines — extract food list state, lookup flow,
  Siri import into separate classes (not urgent, incremental)
- [x] `PerplexityFirebaseService` rate limit now injectable via `clock`
- [x] `cleanOcrText` self-validates input length
- [x] Unused import in `recipe_service_test.dart` (5bb682d)

## Minor

- [x] `HttpClient` now shared per service instance
- [x] `use_build_context_synchronously` warning in
  `settings_page.dart` (5bb682d)
- [x] Doc comment angle brackets in `weight_parser.dart` (5bb682d)

# Pending PRs (from 1.0.5)

- [ ] PR #67 — screenshots + iOS 27 header/search images
- [ ] PR #68 — website (`docs/`) — merge only after 1.0.5 is live on the App Store
- [ ] PR #69 — README — safe to merge any time
