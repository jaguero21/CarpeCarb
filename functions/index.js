const fs = require("fs");
const path = require("path");
const { onCall, HttpsError } = require("firebase-functions/v2/https");
const { defineSecret, defineString } = require("firebase-functions/params");
const { initializeApp } = require("firebase-admin/app");
const { getFirestore } = require("firebase-admin/firestore");

const { createRateLimiter } = require("./src/rateLimit");
const { lookupFoods } = require("./src/perplexity");
const { lookupFoodsUsda } = require("./src/lookup");
const { analyzeRecipe } = require("./src/recipe");
const { cleanOcrText } = require("./src/cleanOcr");
const { createQuotaStore } = require("./src/quota");
const { createAppStore } = require("./src/appStore");
const { createEntitlementStore } = require("./src/entitlements");
const { createHandlers } = require("./src/handlers");

initializeApp();
const db = getFirestore();

const perplexityApiKey = defineSecret("PERPLEXITY_API_KEY");
const usdaApiKey = defineSecret("USDA_API_KEY");
// "web" restores the Perplexity-only lookup without a code change (edit functions/.env and redeploy).
const lookupSource = defineString("LOOKUP_SOURCE", { default: "usda" });
const appStoreIapKey = defineSecret("APP_STORE_IAP_KEY");
const appStoreKeyId = defineSecret("APP_STORE_KEY_ID");
const appStoreIssuerId = defineSecret("APP_STORE_ISSUER_ID");
const appAppleId = defineSecret("APP_APPLE_ID");
const APP_STORE_SECRETS = [appStoreIapKey, appStoreKeyId, appStoreIssuerId, appAppleId];

const BUNDLE_ID = "com.jamesaguero.mycarbtracker";
// StoreKit 2 transactions chain to Apple Root CA - G3.
// SHA-256 63:34:3A:BF:B8:9A:6A:03:EB:B5:7E:9B:3F:5F:A7:BE:7C:4F:5C:75:6F:30:17:B3:A8:C4:88:C3:65:3E:91:79
const APPLE_ROOT_CERTS = [fs.readFileSync(path.join(__dirname, "certs", "AppleRootCA-G3.cer"))];

/**
 * Reads App Store secrets at request time; throws `internal` if any is unset.
 * Values are trimmed: a secret set from a pasted file or `echo` often carries
 * a trailing newline, which breaks the key ID / issuer ID in Apple's JWT.
 */
function readAppStoreConfig() {
  const config = {
    signingKey: appStoreIapKey.value().trim(),
    keyId: appStoreKeyId.value().trim(),
    issuerId: appStoreIssuerId.value().trim(),
    appAppleId: Number(appAppleId.value().trim()),
  };
  const missing = [];
  if (!config.signingKey) missing.push("APP_STORE_IAP_KEY");
  if (!config.keyId) missing.push("APP_STORE_KEY_ID");
  if (!config.issuerId) missing.push("APP_STORE_ISSUER_ID");
  if (!Number.isInteger(config.appAppleId) || config.appAppleId <= 0) missing.push("APP_APPLE_ID");
  if (missing.length > 0) {
    console.error(`[config] Missing or invalid secrets: ${missing.join(", ")}`);
    throw new HttpsError("internal", "Server is not configured.");
  }
  return config;
}

let handlers = null;

/** Builds the handlers once per instance (secrets are only readable at runtime). */
function getHandlers() {
  if (handlers) return handlers;

  const appStore = createAppStore({
    ...readAppStoreConfig(),
    rootCerts: APPLE_ROOT_CERTS,
    bundleId: BUNDLE_ID,
  });
  const now = () => Date.now();
  const quota = createQuotaStore({ db, now });
  const entitlements = createEntitlementStore({ db, appStore, now });

  handlers = createHandlers({
    checkRateLimit: createRateLimiter(db),
    getPremiumStatus: entitlements.getPremiumStatus,
    reserveLookup: quota.reserveLookup,
    releaseLookup: quota.releaseLookup,
    lookupFoods: (sanitized, weight) =>
      // Trimmed and case-folded like the other pasted secrets/config: a value
      // set from a file or the console can carry stray whitespace or casing.
      lookupSource.value().trim().toLowerCase() === "web"
        ? lookupFoods(sanitized, perplexityApiKey.value(), { weight })
        : lookupFoodsUsda(sanitized, {
          perplexityKey: perplexityApiKey.value(),
          // Trimmed like the App Store secrets: a pasted value often ends in a newline.
          usdaKey: usdaApiKey.value().trim(),
        }, { weight }),
    analyzeRecipe: (sanitized) => analyzeRecipe(sanitized, perplexityApiKey.value()),
    cleanOcrText: (text) => cleanOcrText(text, perplexityApiKey.value()),
    verifyTransaction: appStore.verifyTransaction,
    recordTransaction: entitlements.recordTransaction,
    now,
  });
  return handlers;
}

exports.validateAppStoreReceipt = onCall(
  {
    secrets: APP_STORE_SECRETS,
    timeoutSeconds: 30,
  },
  (request) => getHandlers().validateAppStoreReceipt(request)
);

/**
 * Looks up carb counts for one or more food items. Free users get
 * FREE_DAILY_LOOKUP_LIMIT lookups per local day; premium is derived from
 * Apple-verified transactions (see src/entitlements.js).
 *
 * Called over HTTPS from Flutter (PerplexityFirebaseService) and Siri
 * (PerplexityClient.swift) with {"data": {"input", "tzOffsetMinutes"}}.
 */
exports.getMultipleCarbCounts = onCall(
  {
    secrets: [perplexityApiKey, usdaApiKey, ...APP_STORE_SECRETS],
    timeoutSeconds: 60,
    // Keep one instance warm to avoid cold starts
    minInstances: 1,
  },
  (request) => getHandlers().getMultipleCarbCounts(request)
);

/**
 * Analyzes a recipe and returns structured per-serving nutrition data.
 * Uses Perplexity AI to identify ingredients and calculate nutrition per serving.
 *
 * Called over HTTPS from Flutter with {"data": {"recipe", "tzOffsetMinutes"}}.
 */
exports.analyzeRecipe = onCall(
  {
    secrets: [perplexityApiKey, ...APP_STORE_SECRETS],
    timeoutSeconds: 90,
  },
  (request) => getHandlers().analyzeRecipe(request)
);

/**
 * Cleans up garbled OCR text from a handwritten recipe scan.
 * Uses Perplexity sonar (fast model, no web search) to fix
 * misspelled ingredients and measurements. Does not count
 * against the user's daily lookup quota.
 */
exports.cleanOcrText = onCall(
  {
    secrets: [perplexityApiKey, ...APP_STORE_SECRETS],
    timeoutSeconds: 30,
  },
  (request) => getHandlers().cleanOcr(request)
);
