# Pro: plan and launch checklist

Payments are **off**. Every feature is free for everyone, no paywall is
shown, and no purchase code runs. This document describes how Pro is
prepared so it can be switched on later without touching feature code.

## How access is decided

- `PremiumFeature` (TeleprompterCore, `Premium/Entitlements.swift`) lists the
  features that *can* be part of Pro.
- `ProPlan.proFeatures` is the one table that says which of them *will* need
  Pro. Change what Pro includes by editing that set only.
- `FeatureAccess` answers every "can the user use this?" question (features,
  presets, looks, recording formats, scroll modes) and strips locked parts
  from a look or recording settings (`sanitized`). Views and models ask it
  through `EntitlementStore.access`; there are no tier checks in feature code.
- `EntitlementStore.monetizationMode` is `.allFeaturesFree`, which makes
  `FeatureAccess` grant everything and hide all Pro labels.
- In Debug builds, Settings › Developer › **Simulate Free Tier** shows the app
  as a free user would see it once Pro launches: locked items are labelled
  and tapping one explains that it's part of Pro.

## Planned split

| Free | Pro |
| --- | --- |
| Photo camera (HEIF, JPEG), video camera (720p/1080p at 30 fps), prompter with Auto Scroll | 4K, 24 and 60 fps recording; RAW and ProRAW photos |
| Film, Portrait, Lifestyle and Social Media looks | The full Cinematic library and the Industrial collection |
| Golden Hour and Cinematic Warm (free Cinematic samples) | Custom looks and imported LUTs |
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
   Store Connect.
2. Create the three products with the identifiers above, one subscription
   group for monthly and annual, and set the prices.
3. Add a StoreKit configuration file to the project for local testing.
4. Build the purchase screen from `ProStoreCatalog.loadProducts()` with
   `product.purchase()`, Restore Purchases (`AppStore.sync()`), and links to
   the terms and privacy policy.
5. In `AppServices`, create `EntitlementStore(provider: StoreKitEntitlementProvider())`,
   call `refresh()` at launch and for each verified transaction from
   `Transaction.updates`.
6. Set `EntitlementStore.monetizationMode` to `.freemium`.
7. Test with Simulate Free Tier, the StoreKit configuration file and a
   sandbox account: buying, restoring, expiry, refunds, and offline launch
   (entitlements are cached by StoreKit, so a purchase keeps working offline).
