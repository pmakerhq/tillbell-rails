# Changelog

All notable changes to this project are documented in this file. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project adheres to
[Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.11.0] - 2026-12-10

### Added

- `canceled_at` and `cancel_reason` on Google Play and App Store subscriptions: when the
  customer turned off the renewal, and their answer to Google's cancellation survey. Google
  Play reads them from `canceledStateContext.userInitiatedCancellation`; the App Store dates
  the first renewal information that reports the renewal off. Both are cleared when the
  customer takes the cancellation back.
- `bin/rails tillbell:backfill_cancellations` fills them in on subscriptions saved before,
  without emitting events.

## [0.10.0] - 2026-12-04

### Upgrading

- Copy the changes of `tillbell_controller.js` into your app's controller (offers, offer codes,
  the `promotionalOfferUrl` value and the `offerPrice` target), or run
  `bin/rails generate tillbell:install` again and keep your own edits.

### Added

- Offers: `plan_option(offer_id:)` sells a plan with a Google Play offer of its base plan or an
  App Store promotional offer, and `offer_price` shows its price. The bridge contract gains an
  optional `offerId` in `products` and `purchase`, an `offer` in the `products` reply and a
  `promotionalOffer` in `purchase`; messages without them work as before.
- `Tillbell::AppStore.promotional_offer(product_id:, offer_id:, account_token:)` signs an App
  Store promotional offer with `config.apple.subscription_offer_key_id` and
  `subscription_offer_private_key`. The paywall asks `POST /tillbell/promotional_offers` for a
  fresh signature before each purchase, for the offer it rendered only.
- Offer codes: `paywall.redeem_code` and the `redeemCode` bridge message open the App Store
  offer code sheet and record the subscription it gives.

### Changed

- An App Store transaction without `appAccountToken` (a redeemed offer code) is no longer
  refused: the purchase endpoint gives it to the signed-in owner when no other owner holds its
  `originalTransactionId`, and refuses it otherwise. Notifications and the backfill find it by
  `originalTransactionId`, and its charges are recorded.

## [0.9.1] - 2026-11-25

### Upgrading

- Run `bin/rails tillbell:install:migrations db:migrate`: a migration adds the report attempts
  below to `tillbell_external_transactions`.

### Added

- `Tillbell::ExternalTransaction#report_attempts` and `#last_attempt_at`: how many times a
  payment was sent to Google, and when last, for an admin page or an alert.

## [0.9.0] - 2026-11-25

### Added

- Google Play external offers (EEA), opt-in with `config.google.external_offers = true`: the
  Stripe payments of customers an Android app sent to a web checkout are reported to Google
  with the External Transactions API, as the program requires within 24 hours. The first paid
  invoice is reported with the token from Google Play (kept in the subscription metadata under
  `Tillbell::StripeExternalOffers::TOKEN_KEY`), each renewal is linked to it and each refund is
  reported as a full or partial refund. Negative invoices are skipped, renewals whose first
  payment was never recorded emit `external_transaction_orphaned`, and refunds that arrive
  before their payment is reported are retried. See the README, "External offers (EEA)".
- `Tillbell::ExternalTransaction`, in a new `tillbell_external_transactions` table
  (`bin/rails tillbell:install:migrations db:migrate`), keeps what was reported.
  `Tillbell::ExternalTransactionsJob`, to run hourly, reports again what Google could not take
  and emits `external_transaction_overdue` for a payment still unreported after 20 hours.
  `external_transaction_failed` fires for a Stripe invoice or refund still unreported after
  24 hours of retries.
- `Tillbell::GooglePlay::ExternalTransactions.report` and `.refund`, for payments that do not
  come from Stripe.
- `tillbell:check ONLINE=1` checks that the service account may report external transactions
  when external offers are on.
- The `externalOffer` bridge message (`availability`, `token`, `launch`), in
  `docs/bridge-contract.md` and `contract/`.

## [0.8.1] - 2026-11-25

### Fixed

- A purchase no longer fails with a 500 when Google answers 409 `concurrentUpdate` to the
  acknowledge because another call is already updating the purchase: it is synced again a
  minute later, which acknowledges it if it is still pending.

## [0.8.0] - 2026-11-24

### Upgrading

- App Store purchases now create Pay charges, sandbox ones included (TestFlight and App Review
  buy on your production server). If your app sums `Pay::Charge` for revenue, leave them out:
  `Pay::Charge.where.not(id: Pay::AppStore::Charge.sandbox)`.

### Added

- App Store payments are Pay charges: each paid transaction (the first purchase and every
  renewal) is saved as a `Pay::AppStore::Charge`, with what the customer paid in the
  storefront's currency, so revenue reports that sum Pay charges count the App Store. Refunds,
  prorated ones included, set `amount_refunded`; a reversed refund resets it. `sandbox?` and the
  `sandbox` scope tell sandbox and Xcode charges apart. `refund!` raises `Tillbell::Error`: only
  Apple refunds App Store purchases.
- `Tillbell::AppStore.transaction_history`, a client of the App Store Server API's "Get
  Transaction History", configured with `config.apple.issuer_id`, `key_id` and `private_key`.
- `bin/rails tillbell:app_store:backfill_charges` saves the charges of App Store payments made
  before this version, or whose notification never arrived. Idempotent.

## [0.7.0] - 2026-11-14

### Added

- Helpers that work for both stores, so an app needs no `is_a?` on the processor classes:
  `store?` and `store_name` ("Google Play", "App Store") on Pay subscriptions (`store?` on
  customers too), `renewing?` (gives access and has no end date) and `sandbox?` (an App Store
  sandbox purchase or a Google Play license tester's; always false for other processors).
- `Tillbell::Owner#store_subscription`, `#store_on_hold?` and `#owned_store_subscription`, the
  Google Play helpers extended to the App Store, and `#subscriptions_to_cancel_in_store`, the App
  Store subscriptions still renewing that only the customer can stop.
- `Tillbell.store(user_agent)` and the `tillbell_store` view helper: `:app_store` in the Hotwire
  Native iOS app, `:google_play` in the Android one, nil in a browser.
- `Pay::AppStore::Subscription#replacement?` and `#replaced?`, always false, and
  `Tillbell::AppStore::REFUND_URL`.
- `config.apple.allow_xcode_transactions` accepts Xcode StoreKit Testing transactions, unsigned
  by Apple, in the development and test environments only.
- `config.apple.stale_after`: an App Store subscription stops giving access that long after the
  end of a period no notification renewed (`stale?`).
- `price_amount` and `price_currency` on App Store subscriptions.
- `app_store_product_id` on plans (the Google Play `product_id` by default, unless several plans
  share that product; an App Store-only plan has no `product_id`), `paywall.plan_option(plan:)`
  with the ids of the app's store, and `paywall.plan_change` from an App Store subscription.
- The `subscription_reactivated` event, when a customer takes a cancellation back before the end
  of the period.
- `require "tillbell/test_helpers"`: `Tillbell::TestHelpers` creates store subscriptions in a
  host app's tests.
- The paywall controller keeps the last store prices on the device and shows them while the
  store answers. Copy the new `tillbell_controller.js` from the generator template into your app.
- Bridge contract: the iOS component can be limited to the hosts of the app's pages
  (`allowedHosts` in tillbell-ios); a message from another host gets an `error` reply. On
  Android, Hotwire Native's `originTrustPolicy` already does it.

### Changed

- App Store `sandbox?` is also true for Xcode StoreKit Testing purchases.
- `tillbell:check` skips plans without a Google Play `product_id`.

## [0.6.0] - 2026-11-11

### Added

- App Store subscriptions, for the iOS app of [tillbell-ios](https://github.com/pmakerhq/tillbell-ios):
  `Pay::AppStore::Customer` and `Pay::AppStore::Subscription`, set up with
  `config.apple.bundle_id`. `POST /tillbell/purchases` accepts the signed StoreKit 2
  transaction the iOS app sends as its purchase token, verifies Apple's signature without
  calling Apple and checks its `appAccountToken`, the same account id as Google Play.
- `POST /tillbell/notifications/app_store` receives App Store Server Notifications (version 2),
  verified and processed through Pay like Google Play notifications: renewals, billing retries,
  grace periods, expiries and refunds keep the subscription current.
- `app_store?` and the `app_store` scope on Pay customers and subscriptions. `grants_access?`
  gives no access to an App Store subscription in billing retry after the grace period.

### Changed

- Bridge contract: a `pending` purchase reply may come without `purchaseToken`, for an App Store
  purchase waiting for approval (Ask to Buy). The paywall controller then shows the pending
  message. Copy the new `tillbell_controller.js` from the generator template into your app.
- The bridge contract documents how tillbell-ios maps it to StoreKit 2.

## [0.5.1] - 2026-11-11

### Changed

- The gem author and the license holder are now `pmakerhq`.
- The README no longer has an inspiration paragraph in its acknowledgements.

## [0.5.0] - 2026-11-02

### Added

- `grants_access?` on every Pay subscription: it bills and is not paused, and a Google Play
  subscription on hold gives no access (Google requires it), while a Stripe payment being
  retried does.
- `Pay::GooglePlay::Subscription#owned?`: Google still counts the purchase as the customer's
  (a paused subscription and a pending purchase included), so a new purchase would be answered
  `ALREADY_OWNED`.
- `Tillbell::GooglePlay.store_url`: the Play Store page of the app.

### Changed

- README: an "Upgrading" section, starting with 0.4. Documentation comments on `google_play?` (subscriptions),
  `Tillbell::GooglePlay.package_name` and `reset!`.

## [0.4.0] - 2026-10-30

### Added

- `Tillbell::Owner`, to include in the model that declares `pay_customer`: `google_play_subscription`,
  `google_play_on_hold?`, `current_subscription` (the best subscription across processors),
  `billing_subscriptions` and `cancel_billing_subscriptions!` (for closing or deleting an account).
- `billing?` on every Pay subscription: still billed, retried after a failed payment, or paused.
- Events `subscription_renewed`, `payment_failed`, `payment_recovered` and `plan_changed`. They are
  emitted next to the existing events, which are unchanged.
- `config.plans`, `Tillbell.plan`, `Tillbell.replacement_mode(from:, to:)` and `subscription.plan`:
  a catalog of the plans you sell. `tillbell:check` verifies them without `PLANS`.
- `paywall.plan_change(to:, from:)`: the option of a plan change, with the replacement mode chosen
  from the order of the catalog.
- `subscription.replaced_subscription` and `subscription.token_digest` (a purchase identifier that
  is safe to send to analytics).
- Paywall texts in French, Spanish and German (formal address). Their locales become available
  in the host app unless it sets `config.i18n.available_locales`.

### Changed

- `cancel` and `cancel_now!` raise a `Tillbell::Error` (a `Pay::Error`, with Google's error as its
  `cause`) instead of a `Google::Apis::Error` or a `Signet::AuthorizationError`, so a host app
  rescues Pay's error only. Code that rescued the Google errors from `cancel` must rescue
  `Pay::Error` too.

## [0.3.0] - 2026-10-30

### Added

- `bin/rails tillbell:check` (`Tillbell::Check`): checks the package name, the service account
  key, that the engine is mounted and the notification sender, without printing a secret.
  `ONLINE=1` also asks Google (the key, its rights, the subscriptions of the Play Console);
  `PLANS=premium:monthly,premium:yearly` checks the plans the app sells exist and are active.
- The install generator prints the credentials template and the next steps.

### Changed

- README, "Google Play setup": rewritten for someone who has never touched Google Play's
  consoles. What Google needs and why, a credentials template to fill in, a checklist, every
  step in the Play Console and the Cloud Console, the check, a test purchase and a
  troubleshooting table.

## [0.2.0] - 2026-10-30

### Added

- `Tillbell.native?(user_agent)` and the `tillbell_native?` view helper: tell whether the
  app showing the page registered the `tillbell` component, to choose between the paywall
  and another way to pay.
- Details of a `Pay::GooglePlay::Subscription` read from Google's last answer:
  `price_amount` and `price_currency`, `replacement?`, `linked_purchase_token`, `replaced?`,
  `plan_change_pending?`, `deferred_product_id` and `manage_url`.
- `Tillbell::GooglePlay.manage_url(product_id = nil)`: the Play Store page of a
  subscription, for web pages and emails.
- README: detecting the native app, plan changes (replacement modes, `DEFERRED`
  downgrades), subscription details, several processors per customer, closing an account,
  and events during a plan change.

### Changed

- A replaced subscription remembers the purchase token that replaced it (`data["replaced_by"]`)
  and keeps its ended state: a later read of the old token no longer brings it back.
- `cancel` decides whether to ask Google from its subscription state (canceled or expired)
  instead of `auto_renewing`, which is false while a deferred plan change waits for the renewal
  though the subscription will renew.

### Fixed

- `cancel` (and `cancel_now!`) on a subscription Google answers 410 for (a purchase token
  expired for more than 60 days) no longer raises: it made closing an account or deleting an
  owner fail for a customer who left long ago, including for a row still stored as active
  because a notification was missed. The subscription is recorded as ended and
  `subscription_expired` is emitted once. Other errors still raise.

## [0.1.1] - 2026-10-30

### Changed

- Internal: versions are now published to RubyGems by a GitHub Actions workflow when a
  `v*` tag is pushed. The gem itself is unchanged.

## [0.1.0] - 2026-10-30

### Added

- `Pay::GooglePlay` processor: Google Play subscriptions stored as Pay customers and
  subscriptions, next to Stripe or any other Pay processor.
- Server-side purchase verification (`POST /tillbell/purchases`) with an ownership check
  and server-side acknowledgment.
- Real-time developer notifications endpoint (`POST /tillbell/notifications/google_play`)
  authenticated with the Pub/Sub OIDC token and processed through Pay's webhook pipeline.
- Events: `subscription_created`, `subscription_updated`, `subscription_canceled`,
  `subscription_expired`, `subscription_revoked` and `purchase_rejected`.
- `tillbell_paywall` view helper, the `tillbell` Stimulus controller and the bridge
  contract (JSON Schemas) implemented by the native libraries.
- `rails generate tillbell:install`.
- `google_play?` on Pay customers and subscriptions, and a `google_play` scope on both.

### Fixed

- Paywall texts fall back to English in a locale that has no translation, instead of
  rendering a "translation missing" marker.
- Deleting an owner no longer fails on a subscription that already stopped renewing.
- A refunded subscription stays `canceled` when a later read reports it as active.
