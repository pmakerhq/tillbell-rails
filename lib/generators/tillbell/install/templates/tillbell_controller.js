// Tillbell paywall controller, copied into your app by `rails generate tillbell:install`.
// It is yours now: change it as you like. The messages it exchanges with the native app
// are documented in docs/bridge-contract.md of the tillbell gem.
//
// The controller only connects inside a Hotwire Native app that registers the
// "tillbell" bridge component. Everywhere else the paywall keeps its buttons disabled
// and shows its fallback, so a purchase can never start without the native app.
//
// Events dispatched on the paywall element, for your own code to listen to (analytics, for
// example, without changing this file):
//   tillbell:verified  the purchase grants access (detail: the server's answer, with
//                      subscription_status). Cancel the event to stay on the page instead of
//                      going to the success URL.
//   tillbell:status    a status message is shown (detail: { key, message }).
//
// The last prices the store gave are kept on the device and shown while it answers again, so
// the paywall does not open with empty prices. They are only shown: buying waits for the store,
// whose purchase sheet shows the price actually charged.
import { BridgeComponent } from "@hotwired/hotwire-native-bridge"

const PRICES_KEY = "tillbell:prices"

export default class extends BridgeComponent {
  static component = "tillbell"
  static targets = ["plan", "price", "offerPrice", "action", "status", "fallback"]
  static values = { accountId: String, purchaseUrl: String, promotionalOfferUrl: String, successUrl: String, messages: Object }

  connect() {
    super.connect()
    this.fallbackTargets.forEach((element) => element.hidden = true)
    this.#showKeptPrices()
    this.loadPrices()
  }

  // Asks the store (Google Play or the App Store) for the localized price of every plan, and of
  // the offer a plan names, then enables the paywall.
  loadPrices() {
    const products = this.planTargets.map((plan) => {
      const { offerId } = plan.dataset
      return offerId ? { ...this.#productOf(plan), offerId } : this.#productOf(plan)
    })

    this.send("products", { products }, ({ data }) => {
      if (data.result !== "ok") {
        this.#priceTargetsOf().forEach(({ price }) => { if (price) price.textContent = "" })
        return this.#showStatus(data.result === "unavailable" ? "unavailable" : "error")
      }
      this.#keepPrices(data.products)

      this.planTargets.forEach((plan) => {
        const { productId, basePlanId } = this.#productOf(plan)
        const product = data.products.find((p) => p.productId === productId && (p.basePlanId ?? null) === basePlanId)
        const price = plan.closest("label")?.querySelector("[data-tillbell-target~='price']")

        // A product the store no longer offers loses its kept price.
        if (price) price.textContent = product ? product.formattedPrice : ""
        plan.disabled = !product

        // The store leaves out an offer the customer cannot have: the plan is then sold at its
        // regular price, and its purchase does not name the offer.
        const offer = product?.offer
        plan.toggleAttribute("data-offer-available", Boolean(offer))
        plan.closest("label")?.querySelectorAll("[data-tillbell-target~='offerPrice']").forEach((element) => {
          element.textContent = offer ? offer.formattedPrice : ""
          element.hidden = !offer
        })
      })
      this.#setBusy(false)
    })
  }

  // Opens the store's purchase sheet for the checked plan, with its offer when the store has it.
  async purchase() {
    const plan = this.planTargets.find((plan) => plan.checked && !plan.disabled)
    if (!plan) return

    const { oldPurchaseToken, replacementMode, offerId, promotionalOffer } = plan.dataset
    const message = { ...this.#productOf(plan), obfuscatedAccountId: this.accountIdValue }
    if (oldPurchaseToken) Object.assign(message, { oldPurchaseToken, replacementMode })

    this.#setBusy(true)
    if (offerId && plan.hasAttribute("data-offer-available")) {
      message.offerId = offerId
      // App Store: the server signs the offer for this one purchase attempt.
      if (promotionalOffer) {
        const { ok, body } = await this.#post(this.promotionalOfferUrlValue, { offer: promotionalOffer })
        if (!ok) return this.#fail("error")
        message.promotionalOffer = body
      }
    }
    this.send("purchase", message, ({ data }) => this.#handlePurchase(data))
  }

  // Opens the App Store sheet where the customer redeems an offer code, then records the
  // subscription the code gave, like a purchase.
  redeemCode() {
    this.#setBusy(true)
    this.send("redeemCode", {}, async ({ data }) => {
      switch (data.result) {
        case "redeemed":
          return this.#finish(await this.#record(data.purchaseToken))
        case "dismissed":
          return this.#setBusy(false)
        case "unavailable":
          return this.#fail("unavailable")
        default:
          return this.#fail("error")
      }
    })
  }

  // Records again the purchases the store knows for this device's account.
  restorePurchases() {
    this.#setBusy(true)
    this.send("restore", {}, async ({ data }) => {
      if (data.result !== "ok") return this.#fail(data.result === "unavailable" ? "unavailable" : "error")
      if (data.purchases.length === 0) return this.#fail("nothing_to_restore")

      const results = []
      for (const { purchaseToken } of data.purchases) results.push(await this.#record(purchaseToken))
      this.#finish(results.find((result) => result.active) ?? results[0])
    })
  }

  // Opens the store page where the customer manages the subscription.
  manage() {
    const plan = this.planTargets.find((plan) => plan.checked) ?? this.planTargets[0]
    this.send("manage", { productId: plan ? plan.dataset.productId : null })
  }

  async #handlePurchase({ result, purchaseToken }) {
    switch (result) {
      case "purchased":
      case "pending":
        // An App Store purchase waiting for approval (Ask to Buy) has no token yet: the
        // server records it from Apple's notification once it is approved.
        if (!purchaseToken) return this.#fail("pending")
        return this.#finish(await this.#record(purchaseToken))
      case "already_owned":
        return this.restorePurchases()
      case "canceled":
        return this.#setBusy(false)
      case "unavailable":
        return this.#fail("unavailable")
      default:
        return this.#fail("error")
    }
  }

  // Sends the purchase token to Rails, which verifies it with Google or Apple.
  async #record(purchaseToken) {
    this.#showStatus("verifying")
    const { body } = await this.#post(this.purchaseUrlValue, { purchase_token: purchaseToken })
    return body ?? { status: "error" }
  }

  // POSTs JSON to Rails. ok is false, and body null when unreadable, on any failure.
  async #post(url, payload) {
    try {
      const response = await fetch(url, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "Accept": "application/json",
          "X-CSRF-Token": document.querySelector("meta[name='csrf-token']")?.content
        },
        body: JSON.stringify(payload)
      })
      return { ok: response.ok, body: await response.json() }
    } catch {
      return { ok: false, body: null }
    }
  }

  #finish(body) {
    if (body.status === "verified" && body.active) {
      const event = this.dispatch("verified", { detail: body, cancelable: true })
      event.defaultPrevented ? this.#setBusy(false) : this.#visit(this.successUrlValue)
    } else if (body.status === "verified") {
      this.#fail("pending")
    } else if (body.status === "verifying" || body.status === "rejected") {
      this.#fail(body.status)
    } else {
      this.#fail("error")
    }
  }

  #fail(key) {
    this.#showStatus(key)
    this.#setBusy(false)
  }

  #showStatus(key) {
    const message = this.messagesValue[key] ?? key
    this.statusTargets.forEach((element) => element.textContent = message)
    this.dispatch("status", { detail: { key, message } })
  }

  #setBusy(busy) {
    this.actionTargets.forEach((element) => element.disabled = busy)
  }

  #priceTargetsOf() {
    return this.planTargets.map((plan) => ({ plan, price: plan.closest("label")?.querySelector("[data-tillbell-target~='price']") }))
  }

  #showKeptPrices() {
    const prices = this.#keptPrices()
    this.planTargets.forEach((plan) => {
      const price = plan.closest("label")?.querySelector("[data-tillbell-target~='price']")
      const kept = prices[this.#priceKey(this.#productOf(plan))]
      if (price && typeof kept === "string") price.textContent = kept
    })
  }

  #keepPrices(products) {
    const prices = this.#keptPrices()
    products.forEach((product) => prices[this.#priceKey(product)] = product.formattedPrice)
    try {
      localStorage.setItem(PRICES_KEY, JSON.stringify(prices))
    } catch {
      // Storage full or blocked: the next paywall waits for the store, as without it.
    }
  }

  // Storage can be missing, blocked or hold anything: then no price is kept.
  #keptPrices() {
    try {
      const prices = JSON.parse(localStorage.getItem(PRICES_KEY))
      return prices && typeof prices === "object" ? prices : {}
    } catch {
      return {}
    }
  }

  #priceKey({ productId, basePlanId }) {
    return `${productId}:${basePlanId ?? ""}`
  }

  #productOf(plan) {
    return { productId: plan.dataset.productId, basePlanId: plan.dataset.basePlanId ?? null }
  }

  #visit(url) {
    window.Turbo ? window.Turbo.visit(url) : window.location.assign(url)
  }
}
