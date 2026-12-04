require "json_schemer"

# The bridge contract is the specification of the native libraries (tillbell-android,
# tillbell-ios): every example must match its schema, and every schema needs an example.
RSpec.describe "Bridge contract" do
  contract = Tillbell::Engine.root.join("contract")
  schemas = contract.glob("*.json").to_h { |path| [ path.basename(".json").to_s, JSONSchemer.schema(path) ] }

  it "has a schema for every message" do
    expect(schemas.keys).to contain_exactly(
      "products.request", "products.reply", "purchase.request", "purchase.reply", "restore.request", "restore.reply", "manage.request",
      "externalOffer.request", "externalOffer.reply", "redeemCode.request", "redeemCode.reply"
    )
  end

  schemas.each_key do |name|
    it "has at least one example for #{name}" do
      expect(contract.glob("examples/#{name}*.json")).not_to be_empty
    end
  end

  contract.glob("examples/*.json").each do |example|
    name = example.basename(".json").to_s.split(".").first(2).join(".")

    it "accepts the #{example.basename} example" do
      errors = schemas.fetch(name).validate(JSON.parse(example.read)).map { |error| error["error"] }

      expect(errors).to be_empty
    end
  end

  {
    "purchase.request" => [
      { "productId" => "premium", "basePlanId" => "monthly" },
      { "productId" => "premium", "basePlanId" => "monthly", "obfuscatedAccountId" => "a", "oldPurchaseToken" => "t" },
      { "productId" => "premium", "basePlanId" => "monthly", "obfuscatedAccountId" => "a" * 65 },
      { "productId" => "premium", "basePlanId" => "monthly", "obfuscatedAccountId" => "a", "offerId" => "" },
      { "productId" => "p", "basePlanId" => nil, "obfuscatedAccountId" => "a",
        "promotionalOffer" => { "offerId" => "o", "keyId" => "k", "nonce" => "D2E7C6B1-4A5F-4E3B-9C8D-1F0A2B3C4D5E", "signature" => "s", "timestamp" => 1 } },
      { "productId" => "p", "basePlanId" => nil, "obfuscatedAccountId" => "a",
        "promotionalOffer" => { "offerId" => "o", "keyId" => "k", "signature" => "s", "timestamp" => 1 } }
    ],
    "purchase.reply" => [ { "result" => "purchased" }, { "result" => "refunded" } ],
    "products.reply" => [
      { "result" => "ok" },
      { "result" => "ok", "products" => [ { "productId" => "p", "basePlanId" => nil, "formattedPrice" => "€1", "offer" => { "offerId" => "o", "formattedPrice" => "€0.5" } } ] }
    ],
    "redeemCode.reply" => [ { "result" => "redeemed" }, { "result" => "redeemed", "productId" => "p" }, { "result" => "purchased" } ],
    "restore.reply" => [ { "result" => "ok", "purchases" => [ { "productId" => "premium" } ] } ],
    "externalOffer.request" => [
      { "action" => "launch" },
      { "action" => "launch", "url" => "http://example.com/checkout" },
      { "action" => "token", "url" => "https://example.com/checkout" },
      { "action" => "purchase" }
    ],
    "externalOffer.reply" => [ { "result" => "unavailable", "externalTransactionToken" => "t" }, { "result" => "available" } ]
  }.each do |name, messages|
    messages.each do |message|
      it "rejects the #{name} message #{JSON.generate(message)}" do
        expect(schemas.fetch(name).valid?(message)).to be(false)
      end
    end
  end
end
