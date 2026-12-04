module Tillbell
  # Builds the parts of a paywall; yielded by +tillbell_paywall+.
  #
  # Every method takes HTML attributes, so the host app owns the markup and the styles.
  # Texts default to the +tillbell.paywall+ translations.
  class PaywallBuilder
    # +account_id+ is the owner's account id (+obfuscatedAccountId+, +appAccountToken+), which
    # an App Store promotional offer is signed for.
    def initialize(template, account_id: nil)
      @template = template
      @account_id = account_id
    end

    # A radio button for one product, wrapped in a label with the block's content: a Google
    # Play +product_id+ and +base_plan_id+, an App Store +product_id+, or a +plan+ of
    # +Tillbell.plans+ (a name or a plan), whose ids are those of the store of the app showing
    # the page (see +Tillbell.store+; in a browser, those of the store that sells it, Google
    # Play first). A +plan+ the store of the app does not sell renders nothing. Pass +replacing+ (the current
    # Pay::GooglePlay::Subscription) to make it a plan change; +replacement_mode+ is Google's
    # proration mode, e.g. "CHARGE_PRORATED_PRICE", and is passed through untouched.
    #
    # +offer_id+ sells the plan with an offer of the store showing the page: the id of an offer
    # of the base plan on Google Play, of a promotional offer of the product on the App Store.
    # The store gives its price (see +offer_price+) when the customer can have it; otherwise the
    # plan is sold at its regular price. On the App Store the paywall asks the server to sign
    # the offer right before each purchase, and only for the offer rendered here.
    def plan_option(product_id: nil, base_plan_id: nil, plan: nil, checked: false, replacing: nil, replacement_mode: nil, offer_id: nil, **html_options, &block)
      if plan
        plan = find_plan(plan)
        product_id, base_plan_id = plan.product_for(store || (plan.product_id ? :google_play : :app_store)).values_at(:product_id, :base_plan_id)
        return "".html_safe if product_id.blank?
      end
      raise ArgumentError, "plan_option needs a product_id or a plan" if product_id.blank?
      raise ArgumentError, "a plan change needs a replacement_mode" if replacing && replacement_mode.blank?

      radio = tag.input(
        type: "radio", name: "tillbell_plan", value: [ product_id, base_plan_id ].compact.join(":"),
        checked: checked, disabled: true,
        data: {
          tillbell_target: "plan", product_id: product_id, base_plan_id: base_plan_id,
          old_purchase_token: replacing&.processor_id, replacement_mode: replacement_mode,
          offer_id: offer_id, promotional_offer: (promotional_offer_token(product_id, offer_id) if offer_id)
        }.compact
      )
      tag.label(**html_options) { radio + @template.capture(&block) }
    end

    # The plan option for moving from the store subscription +from+ to the plan +to+ of
    # +Tillbell.plans+ (a name or a plan), checked. On Google Play it carries the replacement
    # mode Google needs: prorated for an upgrade, deferred to the next renewal for a downgrade
    # (see +Tillbell.replacement_mode+). On the App Store it is the target product alone: Apple
    # replaces the subscription of the same group by itself. Use it in a paywall that offers
    # this one plan, in the app of the store +from+ was bought in (see +Tillbell.store+): the
    # other store cannot change it.
    def plan_change(to:, from:, **html_options, &block)
      raise ArgumentError, "plan_change needs the current store subscription (from:)" if from.nil?

      target = find_plan(to)
      if from.app_store?
        raise ArgumentError, "#{to.inspect} is the current plan" if from.plan == target
        raise ArgumentError, "#{to.inspect} has no App Store product" if target.app_store_product_id.blank?

        return plan_option(**target.product_for(:app_store), checked: true, **html_options, &block)
      end

      current = from.plan || raise(ArgumentError, "the current subscription (#{from.processor_plan}:#{from.base_plan_id}) is not in Tillbell.plans")
      plan_option(product_id: target.product_id, base_plan_id: target.base_plan_id, checked: true, replacing: from,
                  replacement_mode: Tillbell.replacement_mode(from: current, to: target), **html_options, &block)
    end

    # Placeholder for the localized price, filled in from Google Play. Use it inside a
    # +plan_option+ block.
    def price(placeholder = "", **html_options)
      tag.span(placeholder, **with_data(html_options, tillbell_target: "price"))
    end

    # Placeholder for the localized price of the plan's offer (see +plan_option+'s +offer_id+),
    # filled in from the store and hidden while the store offers none. Use it inside a
    # +plan_option+ block.
    def offer_price(placeholder = "", **html_options)
      tag.span(placeholder, hidden: true, **with_data(html_options, tillbell_target: "offerPrice"))
    end

    # Starts the purchase of the checked plan.
    def submit(text = t("submit"), **html_options)
      button(text, "purchase", **html_options)
    end

    # Asks Google Play for existing purchases and records them again, e.g. after a reinstall.
    def restore(text = t("restore"), **html_options)
      button(text, "restorePurchases", **html_options)
    end

    # Opens the App Store sheet where the customer redeems an offer code; renders nothing outside
    # the iOS app. Google Play takes codes in its purchase sheet, so Android needs no button.
    def redeem_code(text = t("redeem_code"), **html_options)
      return "".html_safe unless store == :app_store

      button(text, "redeemCode", **html_options)
    end

    # Opens the Play Store subscription page.
    def manage(text = t("manage"), **html_options)
      button(text, "manage", **html_options)
    end

    # Live region where the controller writes status messages.
    def status(**html_options)
      tag.p(role: "status", aria: { live: "polite" }, **with_data(html_options, tillbell_target: "status"))
    end

    # Shown until the native component connects, i.e. in a browser or an outdated app.
    def fallback(text = t("fallback"), **html_options, &block)
      content = block ? @template.capture(&block) : text
      tag.div(content, **with_data(html_options, tillbell_target: "fallback"))
    end

    private
      def find_plan(plan)
        plan.is_a?(Tillbell::Plan) ? plan : Tillbell.plan(plan) || raise(ArgumentError, "#{plan.inspect} is not in Tillbell.plans")
      end

      # In the iOS app, a token naming the promotional offer for this owner, which the
      # promotional offer endpoint signs; nil elsewhere, where the offer id alone is enough.
      def promotional_offer_token(product_id, offer_id)
        return unless store == :app_store
        raise ArgumentError, "an App Store offer needs the paywall's account_id" if @account_id.blank?

        Tillbell::AppStore.offer_verifier.generate({ "product_id" => product_id, "offer_id" => offer_id, "account_id" => @account_id }, expires_in: 1.day)
      end

      # The store of the app showing the page; Google Play ids in a browser, where the paywall
      # never connects anyway.
      def store
        Tillbell.store(@template.request.user_agent)
      end

      def button(text, action, **html_options)
        tag.button(text, type: "button", disabled: true,
          **with_data(html_options, tillbell_target: "action", action: "tillbell##{action}"))
      end

      # Adds the data attributes the controller relies on to the caller's attributes,
      # keeping any data attribute the caller passed.
      def with_data(html_options, data)
        html_options.merge(data: data.merge(html_options.fetch(:data, {})))
      end

      def tag
        @template.tag
      end

      def t(key)
        Tillbell.translate(key)
      end
  end
end
