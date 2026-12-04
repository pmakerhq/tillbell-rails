# Bridge contract

This document specifies the messages exchanged between the Tillbell paywall (a Rails page
with the `tillbell` Stimulus controller) and the native `tillbell` bridge component of a
Hotwire Native app. It is the specification of
[tillbell-android](https://github.com/pmakerhq/tillbell-android) and of
[tillbell-ios](https://github.com/pmakerhq/tillbell-ios). It was written for Google Play first;
[On the App Store](#on-the-app-store) says how its fields map to StoreKit 2. You do not need to read the Ruby code to implement it.

Every message is described by a JSON Schema (draft 2020-12) in [`contract/`](../contract), with
examples in [`contract/examples/`](../contract/examples). The Rails test suite validates every
example against its schema; native libraries should validate their replies against the same
files (copy them or fetch them from this repository at a tagged version).

## Transport

Messages use the [Hotwire Native bridge](https://native.hotwired.dev/overview/bridge-components)
(`@hotwired/hotwire-native-bridge`, formerly Strada).

- **Component name:** `tillbell`. The native app registers a `BridgeComponent` with this
  name; it coexists with any other component.
- The page sends `products`, `purchase`, `restore`, `manage`, `externalOffer` and `redeemCode`. The native
  component answers all of them but `manage` by replying to the same message
  (`replyTo(event, data)` on Android); `manage` gets no reply.
- The bridge adds a `metadata` object (`{ "url": ... }`) to every message the page sends.
  Native code only reads it to check where the message comes from (see below).
- The page only loads the controller when the app's user agent lists the `tillbell`
  component. In a browser, or in an app version without the component, the paywall shows its
  fallback and no message is ever sent.

## Rules for native implementations

- **The server decides.** The native side runs the purchase flow and reports the result. It
  never decides who has access.
- **Never acknowledge purchases.** The server acknowledges after verifying them.
  Acknowledging on both sides is a bug.
- **Identifiers come from the server.** Pass `obfuscatedAccountId` unchanged to
  `BillingFlowParams.Builder.setObfuscatedAccountId`. Never derive an identifier on the device,
  and never use an e-mail.
- **Prices come from Google Play** (`ProductDetails`), never from the app or the page.
- **Pending purchases** must be enabled (`enablePendingPurchases`), as Play requires.
- **Always reply** to `products`, `purchase`, `restore`, `externalOffer` and `redeemCode`, including on
  errors, so the page never waits forever.
- **Only your pages may buy.** On iOS the app can be configured with the hosts of its pages
  (`TillbellComponent.allowedHosts`). The host of `metadata.url` must then be one of them,
  compared without case: any other message, or one without a readable URL, gets an `error`
  reply with a `message`, and `manage` is ignored. Without allowed hosts, every page is
  accepted. On Android, Hotwire Native (1.4 and later) already drops messages from frames and
  from origins its `originTrustPolicy` does not trust.

## Messages

### `products`

The page asks for the price of every plan it shows, as soon as it connects.

Request ([schema](../contract/products.request.json)):

```json
{ "products": [ { "productId": "premium", "basePlanId": "monthly" },
                { "productId": "premium", "basePlanId": "yearly" } ] }
```

`basePlanId` is `null` when the page does not name a base plan; the native side then uses the
product's only base plan.

Reply ([schema](../contract/products.reply.json)):

```json
{ "result": "ok",
  "products": [ { "productId": "premium", "basePlanId": "monthly", "formattedPrice": "€4.99" },
                { "productId": "premium", "basePlanId": "yearly", "formattedPrice": "€49.99" } ] }
```

- `formattedPrice` is the `formattedPrice` of the base plan's regular (last) pricing phase.
- Plans Google Play does not know are left out; the page disables them.
- `result` is `unavailable` when billing cannot be used on the device
  (`BILLING_UNAVAILABLE`), and `error` otherwise. `products` is then omitted and `message` may
  carry a developer-facing detail.

The page enables its buttons only after an `ok` reply.

**Offers.** A plan the page sells with an offer adds its `offerId` (the id of an offer of the
base plan, `SubscriptionOfferDetails.getOfferId()`):

```json
{ "products": [ { "productId": "premium", "basePlanId": "monthly", "offerId": "first-month-40" } ] }
```

When the offer exists for the customer, its product in the reply carries an `offer`: the
`formattedPrice` of the offer's first pricing phase and the number of billing periods it lasts
(`billingCycleCount`):

```json
{ "productId": "premium", "basePlanId": "monthly", "formattedPrice": "€4.99",
  "offer": { "offerId": "first-month-40", "formattedPrice": "€2.99", "periods": 1 } }
```

An offer that does not exist, or that Google Play does not give this customer, is left out: no
`offer`, never an error. The page then sells the plan at its regular price.

### `purchase`

The customer tapped "Subscribe". The native side launches the Google Play purchase sheet.

Request ([schema](../contract/purchase.request.json)):

```json
{ "productId": "premium", "basePlanId": "monthly",
  "obfuscatedAccountId": "6f1c2a8e-3b7d-4e59-9a0c-2d4f8b1e7c35" }
```

**Plan change.** When the page replaces an existing subscription, it adds the old purchase
token and Google's replacement mode. Pass both to `SubscriptionUpdateParams`; never choose a
mode on the device:

```json
{ "productId": "premium", "basePlanId": "yearly",
  "obfuscatedAccountId": "6f1c2a8e-3b7d-4e59-9a0c-2d4f8b1e7c35",
  "oldPurchaseToken": "old-purchase-token", "replacementMode": "CHARGE_PRORATED_PRICE" }
```

`replacementMode` is one of `WITH_TIME_PRORATION`, `CHARGE_PRORATED_PRICE`,
`WITHOUT_PRORATION`, `CHARGE_FULL_PRICE`, `DEFERRED` (`SubscriptionUpdateParams.ReplacementMode`).

**Offer.** When `products` returned an `offer` for the plan, the page adds its `offerId`. Buy the
`offerToken` of the `SubscriptionOfferDetails` whose `basePlanId` and `offerId` both match
(`ProductDetailsParams.Builder.setOfferToken`). When there is none, reply
`{ "result": "unavailable", "message": "offer_not_found" }`: never fall back to the base plan's
price, which the customer did not agree to.

```json
{ "productId": "premium", "basePlanId": "monthly",
  "obfuscatedAccountId": "6f1c2a8e-3b7d-4e59-9a0c-2d4f8b1e7c35", "offerId": "first-month-40" }
```

Promotion codes need nothing from the page: Google Play takes them in its purchase sheet.

Reply ([schema](../contract/purchase.reply.json)):

```json
{ "result": "purchased", "productId": "premium", "purchaseToken": "..." }
```

| `result` | When | Fields |
|---|---|---|
| `purchased` | `PurchasesUpdatedListener` returns `OK` with a purchase in state `PURCHASED` | `productId`, `purchaseToken` |
| `pending` | `OK` with a purchase in state `PENDING` (e.g. cash payment) | `productId`, `purchaseToken` (always on Google Play; none for an App Store purchase waiting for approval) |
| `canceled` | `USER_CANCELED` | none |
| `already_owned` | `ITEM_ALREADY_OWNED` | none |
| `unavailable` | `BILLING_UNAVAILABLE`, `SERVICE_UNAVAILABLE`, `FEATURE_NOT_SUPPORTED` | `message` (optional) |
| `error` | any other code, or no purchase in the result (for a plan change, after looking the new purchase up, below) | `message` (optional) |

**Plan change without its new purchase in the result.** A plan change can succeed without the new
purchase in the result of the purchase sheet. When the request was a plan change and the result is
`OK` without that purchase, the native side asks Google Play for the purchases of the account
(`queryPurchases`) and replies with the new one, never with `oldPurchaseToken`: Google gives a
replacement a new purchase token, a `DEFERRED` one included, whose pending change is reported on
the new token. The new purchase is the one of the requested `productId`, or of the product being
replaced (a deferred replacement stays associated with it until the renewal), or, when the
replaced purchase is no longer listed, the only other purchase. When there is none, or several that
cannot be told apart, it replies `error`, so the page never shows a plan change that did not happen.
A failed lookup is replied like any failed query (`unavailable` or `error`).

If the activity is recreated while the purchase sheet is open, the native side must still
reply once the result arrives, or reply `error`. A purchase must never be lost silently.

What the page does next:

- `purchased` and `pending`: it posts the token to `POST /tillbell/purchases` (see below). A
  `pending` reply without a token shows the pending message: the server records the purchase
  from the store's notification once it completes.
- `already_owned`: it sends `restore`.
- `canceled`: it re-enables the buttons.
- `unavailable` and `error`: it shows a message.

### `restore`

The customer tapped "Restore purchases", or the page received `already_owned`.

Request ([schema](../contract/restore.request.json)): `{}`

Reply ([schema](../contract/restore.reply.json)):

```json
{ "result": "ok", "purchases": [ { "productId": "premium", "purchaseToken": "..." } ] }
```

`purchases` lists the subscription purchases returned by `queryPurchasesAsync` (it can be
empty). The page posts each token to the server.

### `redeemCode`

The customer tapped "Redeem a code". App Store only: Google Play takes promotion codes in its
purchase sheet, so tillbell-android replies `unavailable`.

Request ([schema](../contract/redeemCode.request.json)): `{}`

Reply ([schema](../contract/redeemCode.reply.json)):

```json
{ "result": "redeemed", "productId": "premium.monthly", "purchaseToken": "..." }
```

| `result` | When | Fields |
|---|---|---|
| `redeemed` | A new verified subscription transaction appeared while the sheet was open | `productId`, `purchaseToken` |
| `dismissed` | The sheet closed without one | none |
| `unavailable` | The store has no offer code sheet (Google Play) | `message` (optional) |
| `error` | Anything else | `message` (optional) |

The page posts the `purchaseToken` of a redeemed code to the server, as for `purchased`.

### `manage`

The customer tapped "Manage subscription". No reply.

Request ([schema](../contract/manage.request.json)):

```json
{ "productId": "premium" }
```

Open `https://play.google.com/store/account/subscriptions?sku=<productId>&package=<packageName>`,
or the page without parameters when `productId` is `null`.

### `externalOffer`

Google Play's [external offers program](https://support.google.com/googleplay/android-developer/answer/14372887)
lets an Android app send customers of the European Economic Area to a web checkout instead of
the Google Play purchase sheet. The page runs the flow in three steps, each one an
`externalOffer` message with an `action`. The native side uses the billing program API of the
Play Billing Library (`BillingProgram.EXTERNAL_OFFER`, enabled on its `BillingClient` with
`enableBillingProgram`).

Request ([schema](../contract/externalOffer.request.json)):

```json
{ "action": "availability" }
{ "action": "token" }
{ "action": "launch", "url": "https://example.com/checkout/cs_test_a1b2c3" }
```

| `action` | Play Billing call | `ok` reply |
|---|---|---|
| `availability` | `isBillingProgramAvailableAsync(EXTERNAL_OFFER)` | the device and the customer's country may use external offers |
| `token` | `createBillingProgramReportingDetailsAsync(EXTERNAL_OFFER)` | `externalTransactionToken`, the token the server reports the payment with |
| `launch` | `launchExternalLink` with `LINK_TO_DIGITAL_CONTENT_OFFER` and `LAUNCH_IN_EXTERNAL_BROWSER_OR_APP` | Google showed its information screen and opened `url` |

Reply ([schema](../contract/externalOffer.reply.json)):

```json
{ "result": "ok", "externalTransactionToken": "..." }
```

| `result` | When |
|---|---|
| `ok` | `OK` |
| `unavailable` | `BILLING_UNAVAILABLE`, `FEATURE_NOT_SUPPORTED`, or a store without external offers (the App Store) |
| `canceled` | `USER_CANCELED`: the customer left Google's information screen |
| `error` | any other code, a malformed request, or `ok` without a token for `token` |

Rules:

- **A fresh token for every checkout.** The page asks for `token` right before it creates the
  checkout, never caches it, and passes it to the server, which keeps it with the payment and
  reports the payment to Google with it (see the README, "External offers").
- **Google opens the link.** `launch` lets Play show its information screen and open `url` in
  the browser. The native side never opens the URL itself, and the page never falls back to a
  checkout inside the WebView: that would be steering outside the program.
- **Only `https` links.** `launch` with any other URL is refused by the schema; reply `error`.

**External offer or in-app purchase.** When `availability` replies `ok`, the page offers the
web checkout and hides the Google Play purchase buttons: the external offer wins. Customers for
whom it replies anything else, and every App Store customer, keep the in-app purchase.

## On the App Store

tillbell-ios implements the same messages with StoreKit 2:

- `productId` is the App Store product identifier and `basePlanId` must be `null`: each
  subscription duration is its own product. A plan with a base plan is left out of `products`,
  and `purchase` replies `error`.
- `formattedPrice` is `Product.displayPrice`.
- `obfuscatedAccountId` must be a UUID: it is passed unchanged as the `appAccountToken`.
- `purchaseToken` is the signed transaction (`VerificationResult.jwsRepresentation`), which the
  server verifies without calling Apple.
- A plan change sends `oldPurchaseToken` and `replacementMode` as on Google Play; the App Store
  ignores them and replaces the subscription of the same subscription group itself.
- A purchase waiting for approval (Ask to Buy) replies `pending` without `purchaseToken`.
- `offerId` in `products` names a promotional offer of the product
  (`Product.SubscriptionInfo.promotionalOffers`); its `offer` gives the offer's `displayPrice`
  and `periodCount`. `purchase` ignores `offerId` alone: with `promotionalOffer`, signed by the
  server for this purchase only, it passes
  `Product.PurchaseOption.promotionalOffer(offerID:keyID:nonce:signature:timestamp:)` next to
  the `appAccountToken`. A refused signature or offer replies `error` with a `message`.
- `redeemCode` presents `AppStore.presentOfferCodeRedeemSheet(in:)`. When a new verified
  subscription transaction arrives while the sheet is open (`Transaction.updates`), it replies
  `redeemed` with its `jwsRepresentation`, otherwise `dismissed`. Transactions are finished as
  for purchases. A redeemed code's transaction has no `appAccountToken`: the server gives it to
  the signed-in owner who posts it first, and refuses it to anyone else afterwards.
- `restore` lists `Transaction.currentEntitlements`, without family-shared ones.
- `manage` opens the App Store subscription management sheet.
- `externalOffer` replies `unavailable`: the App Store has no external offers program.

## After the purchase: page to server

This part does not involve native code, and is documented for completeness. The page posts
the token to the Rails app:

```
POST /tillbell/purchases
Content-Type: application/json
X-CSRF-Token: <token>

{ "purchase_token": "..." }
```

| HTTP | `status` | Meaning | Page |
|---|---|---|---|
| 200 | `verified` | Recorded. `active` tells whether it grants access (a pending purchase does not). | Visits `success_url` when `active`, else shows the pending message. |
| 202 | `verifying` | Google could not be reached; verified in the background (Google Play only). | Shows the "checking" message. |
| 403 | `rejected` | The purchase belongs to another account. | Shows the rejected message. |
| 422 | `invalid` | Google does not know this token, or Apple did not sign this transaction for this app. | Shows the error message. |

Before an App Store purchase with a promotional offer, the page asks the server to sign it,
with the token the paywall rendered for the plan (Apple accepts a signature for one purchase
attempt only):

```
POST /tillbell/promotional_offers
{ "offer": "<token>" }
```

It answers the `promotionalOffer` object of `purchase`, 422 for a token rendered for another
owner or tampered with, and 503 when no key is configured.
