RSpec.describe "POST /tillbell/promotional_offers" do
  let(:user) { User.create!(email: "ada@example.com") }
  let(:account_id) { Pay::GooglePlay::Customer.for(user).processor_id }
  let(:key) { OpenSSL::PKey::EC.generate("prime256v1") }

  before do
    Tillbell.apple.subscription_offer_key_id = "OFFERKEY01"
    Tillbell.apple.subscription_offer_private_key = key.private_to_pem
  end

  after { Tillbell.apple.subscription_offer_key_id = Tillbell.apple.subscription_offer_private_key = nil }

  def token(account_id: self.account_id, **offer)
    Tillbell::AppStore.offer_verifier.generate({ "product_id" => "premium.monthly", "offer_id" => "first-month-40", "account_id" => account_id }.merge(offer.stringify_keys))
  end

  def post_offer(offer, signed_in: user)
    post "/tillbell/promotional_offers", params: { offer: offer }, as: :json, headers: { "X-User-Id" => signed_in&.id.to_s }
  end

  it "signs the offer the paywall rendered, for the signed-in owner" do
    post_offer(token)

    expect(response).to have_http_status(:ok)
    offer = response.parsed_body
    expect(offer).to include("offerId" => "first-month-40", "keyId" => "OFFERKEY01")
    signed = [ "com.example.app", "OFFERKEY01", "premium.monthly", "first-month-40", account_id, offer["nonce"], offer["timestamp"].to_s ].join("\u2063")
    expect(key.verify(OpenSSL::Digest.new("SHA256"), Base64.strict_decode64(offer["signature"]), signed)).to be(true)
  end

  it "refuses a token rendered for another owner, or forged" do
    post_offer(token(account_id: SecureRandom.uuid))
    expect(response).to have_http_status(:unprocessable_content)

    post_offer("#{token}x")
    expect(response).to have_http_status(:unprocessable_content)
  end

  it "answers 401 to a visitor who is not signed in" do
    post_offer(token, signed_in: nil)

    expect(response).to have_http_status(:unauthorized)
  end

  it "answers 503 when no key is configured to sign" do
    Tillbell.apple.subscription_offer_private_key = nil

    post_offer(token)

    expect(response).to have_http_status(:service_unavailable)
  end
end
