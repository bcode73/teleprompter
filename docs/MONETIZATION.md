# Pro: plan and launch checklist

Pro is **on**: `EntitlementStore.monetizationMode` is `.freemium`, so Pro
features lock until the Apple Account owns a plan, and the purchase screen
opens from Settings and from any locked feature. In TestFlight and debug
builds, purchases use Apple's sandbox and are never charged, so buying any
plan there unlocks everything for testing.

## How access is decided

- `PremiumFeature` (TeleprompterCore, `Premium/Entitlements.swift`) lists the
  features that *can* be part of Pro.
- `ProPlan.proFeatures` is the one table that says which of them *will* need
  Pro. Change what Pro includes by editing that set only. `ProPlan.benefits`
  is the list the purchase screen shows; a test checks that it covers every
  Pro feature.
- `FeatureAccess` answers every "can the user use this?" question (features,
  presets, looks, recording formats, scroll modes) and strips locked parts
  from a look or recording settings (`sanitized`). Views and models ask it
  through `EntitlementStore.access`; there are no tier checks in feature code.
- `EntitlementStore.monetizationMode` is `.freemium`. Setting it to
  `.allFeaturesFree` makes `FeatureAccess` grant everything and hide all Pro
  labels (and brings back Preview Pro Launch in test builds).
- `PurchaseStore` loads the products, buys and restores them with StoreKit 2,
  listens for transactions (renewals, refunds, Ask to Buy approvals,
  purchases on other devices) and tells `EntitlementStore` whether the
  Apple Account owns Pro.

## The purchase screen

`PaywallView` (Features/Pro) shows what Pro includes, the three plans with
StoreKit's localized prices (the yearly plan's saving is worked out from the
real prices), any introductory offer the account can still use, the
subscription terms, Restore Purchases, Terms of Use and, once
`PRIVACY_POLICY_URL` is set, Privacy Policy. Owners see their plan, a
Manage Subscription button for subscriptions, and no plans.

It opens from:

- **Settings › Lumacue Pro**, shown once Pro is on sale and in test builds.
- **Any locked feature** (a Pro look, Voice Follow, 4K, RAW, an advanced
  adjustment). Features are only locked in freemium mode.

### Trying it on TestFlight

In a TestFlight or debug build, Settings › Testing › **Preview Pro Launch**
switches the app to freemium: Pro features lock, and buying Pro unlocks
them. TestFlight purchases use Apple's sandbox and are never charged. The
products must exist in App Store Connect first (below). In the App Store
version the switch isn't shown.

`Config/Lumacue.storekit` holds the same products for StoreKit's local test
environment; the simulator tests in `TeleprompterTests/PurchaseTests.swift`
use it to buy each plan, check Ask to Buy and subscription expiry.

## Planned split

| Free | Pro |
| --- | --- |
| Photo camera (HEIF, JPEG), video camera (720p/1080p at 30 fps), prompter with Auto Scroll | 4K, 24 and 60 fps recording; RAW and ProRAW photos |
| Film, Portrait, Lifestyle, Social Media, Black & White, Travel, Wedding and Food & Product looks | The full Cinematic library and the Industrial, Blockbuster, Film Stocks and Night & Neon collections |
| Free samples: Golden Hour, Cinematic Warm, Desert Epic, Warm Negative 400, Neon Noir | Custom looks and imported LUTs |
| Look intensity, favourites, recents, before/after | The look adjustment panel and advanced grading (gamma, colour balance, fade, vignette, grain, sharpness) |
| Photo editor: crop, straighten, rotate, flip, aspect ratio, exposure, contrast, highlights, shadows, colour | Video editor brightness and contrast |
| Video trim; unified library, import, share, save to Photos | Voice Follow |

"Premium export options" are not defined yet: there are no export options to
gate today. When some are added, add a `PremiumFeature` case for them and put
it in `ProPlan.proFeatures`.

## Products

Created in App Store Connect when Pro launches. Identifiers are derived from
the bundle identifier (`ProProduct.identifier(bundleIdentifier:)`), so they
follow the app if it's renamed:

| Plan | Identifier | Type |
| --- | --- | --- |
| Monthly | `<bundle id>.pro.monthly` | Auto-renewable subscription |
| Annual | `<bundle id>.pro.annual` | Auto-renewable subscription (same group) |
| Lifetime | `<bundle id>.pro.lifetime` | Non-consumable |

With the bundle identifier `com.samsec.studio` these are
`com.samsec.studio.pro.monthly`, `com.samsec.studio.pro.annual` and
`com.samsec.studio.pro.lifetime`.

## Proposed prices

These are proposals for setting up the products in App Store Connect. They
are **not** stored in the app: the purchase screen must show StoreKit's
localized `Product.displayPrice` for the user's storefront.

| Plan | International (USD) | Nigeria (NGN) |
| --- | --- | --- |
| Monthly | $3.99 | ₦1,500 |
| Annual | $24.99 | ₦9,900 |
| Lifetime | $49.99 | ₦19,900 |

App Store Connect sets prices per storefront from Apple's price points, so
the Nigerian prices are set as custom prices for that storefront, using the
nearest available price points.

## Launch checklist

1. Accept the Paid Apps agreement and add banking and tax details in App
   Store Connect (Business › Agreements).
2. Create the three products with the identifiers above: a subscription
   group "Lumacue Pro" with monthly and annual, and a non-consumable
   lifetime purchase. Set the prices, display names and a review
   screenshot of the purchase screen for each.
3. Privacy policy: done. It's at https://lumacue.samsec-studio.com/privacy/
   (the `PRIVACY_POLICY_URL` build setting), with support at /support/ and
   terms at /terms/. Use those addresses in App Store Connect too (App
   Information › Privacy Policy URL, and the version's Support URL). The
   in-app terms link goes to Apple's standard licence agreement
   (`Branding.termsOfUseURL`).
4. Try it in TestFlight with Preview Pro Launch: buy each plan, restore on a
   second device, cancel, and launch offline (StoreKit caches entitlements).
5. Done: `EntitlementStore.monetizationMode` is `.freemium`.
6. Submit the app version together with the three products for review.
