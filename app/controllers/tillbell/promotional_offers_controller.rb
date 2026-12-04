module Tillbell
  # Signs an App Store promotional offer for the signed-in owner, right before the paywall
  # starts its purchase. Apple accepts a signature for one purchase attempt only, so it cannot
  # be rendered with the page: a canceled purchase would leave the paywall with a used one.
  #
  # The page posts +offer+, the token Tillbell::PaywallBuilder#plan_option rendered for the
  # plan: the customer cannot get another offer than the one the server showed them.
  #
  # Responds with the +promotionalOffer+ of the bridge contract's +purchase+ message, 422 for
  # a token that is invalid, expired or rendered for another owner, and 503 when the signing
  # key is not configured.
  class PromotionalOffersController < Tillbell.parent_controller.constantize
    def create
      owner = instance_exec(&Tillbell.current_owner)
      return head :unauthorized if owner.nil?

      offer = AppStore.offer_verifier.verified(params.expect(:offer))
      account_id = Pay::GooglePlay::Customer.for(owner).processor_id
      return head :unprocessable_content unless offer.is_a?(Hash) && offer["account_id"] == account_id

      render json: AppStore.promotional_offer(product_id: offer["product_id"], offer_id: offer["offer_id"], account_token: account_id)
    rescue Tillbell::Error => error
      Rails.logger.error "[Tillbell] Cannot sign a promotional offer: #{error.message}"
      head :service_unavailable
    end
  end
end
