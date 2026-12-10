require "rake"

RSpec.describe "tillbell:check" do
  let(:google) do
    ActiveSupport::OrderedOptions.new.merge(
      package_name: "com.example.app", pubsub_service_account_email: "push@project.iam.gserviceaccount.com",
      service_account_json: { "type" => "service_account", "client_email" => "api@project.iam.gserviceaccount.com",
                              "private_key" => OpenSSL::PKey::RSA.generate(2048).to_pem }.to_json
    )
  end

  before do
    Rails.application.load_tasks unless Rake::Task.task_defined?("tillbell:check")
    Rake::Task["tillbell:check"].reenable
    allow(Tillbell).to receive(:google).and_return(google)
  end

  it "prints one line per check and succeeds when nothing is wrong" do
    expect { Rake::Task["tillbell:check"].invoke }
      .to output(/OK   Android package name: com\.example\.app.*Everything is in place\./m).to_stdout
  end

  it "reminds that Google was not asked" do
    expect { Rake::Task["tillbell:check"].invoke }.to output(/ONLINE=1/).to_stdout
  end

  it "aborts with a pointer to the README when something will not work" do
    google.pubsub_service_account_email = nil

    expect { Rake::Task["tillbell:check"].invoke }
      .to raise_error(SystemExit).and output(/FAIL Notification sender/).to_stdout.and output(/Google Play setup/).to_stderr
  end

  describe "ONLINE and PLANS" do
    let(:service) { double("AndroidPublisherService") }
    let(:subscription) do
      Google::Apis::AndroidpublisherV3::Subscription.new(
        base_plans: [ Google::Apis::AndroidpublisherV3::BasePlan.new(base_plan_id: "monthly", state: "ACTIVE") ]
      )
    end

    around do |example|
      saved = ENV.to_h.slice("ONLINE", "PLANS")
      example.run
    ensure
      %w[ONLINE PLANS].each { |name| ENV.delete(name) }
      ENV.update(saved)
    end

    before do
      allow(Tillbell::GooglePlay).to receive(:service).and_return(service)
      allow(service).to receive(:get_purchase_subscriptionsv2).and_raise(Google::Apis::ClientError.new("unknown", status_code: 404))
      allow(service).to receive(:get_monetization_subscription).and_return(subscription)
    end

    it "asks Google about each plan of PLANS, whatever the spaces around them" do
      ENV["ONLINE"] = "1"
      ENV["PLANS"] = " premium:monthly , premium:monthly "

      expect { Rake::Task["tillbell:check"].invoke }.to output(/OK   Subscription premium \(base plan monthly\): active/).to_stdout
      expect(service).to have_received(:get_monetization_subscription).twice
    end

    it "checks Tillbell.plans when PLANS is not set" do
      original = Tillbell.plans
      Tillbell.plans = [ { name: :premium, product_id: "premium", base_plan_id: "monthly" } ]
      ENV["ONLINE"] = "1"

      expect { Rake::Task["tillbell:check"].invoke }.to output(/OK   Subscription premium \(base plan monthly\): active/).to_stdout
    ensure
      Tillbell.plans = original
    end

    it "does not ask Google for ONLINE=0 or ONLINE=false" do
      %w[0 false].each do |off|
        Rake::Task["tillbell:check"].reenable
        ENV["ONLINE"] = off

        expect { Rake::Task["tillbell:check"].invoke }.to output(/Google was not asked/).to_stdout
      end
      expect(Tillbell::GooglePlay).not_to have_received(:service)
    end
  end
end

RSpec.describe "tillbell:app_store:backfill_charges" do
  before do
    Rails.application.load_tasks unless Rake::Task.task_defined?("tillbell:app_store:backfill_charges")
    Rake::Task["tillbell:app_store:backfill_charges"].reenable
  end

  it "backfills every App Store subscription and aborts after them when one failed" do
    user = User.create!(email: "ada@example.com")
    ok = create_app_store_subscription(user)
    failing = create_app_store_subscription(user, original_transaction_id: "2")
    allow(Tillbell::AppStore).to receive(:backfill_charges).with(ok).and_return(3)
    allow(Tillbell::AppStore).to receive(:backfill_charges).with(failing).and_raise(Tillbell::Error, "App Store Server API answered 401")

    expect { Rake::Task["tillbell:app_store:backfill_charges"].invoke }
      .to output(/OK   #{ok.token_digest}: 3 charge\(s\).*FAIL #{failing.token_digest}: App Store Server API answered 401/m).to_stdout
      .and output(/1 subscription\(s\) failed/).to_stderr
      .and raise_error(SystemExit)
  end
end

RSpec.describe "tillbell:backfill_cancellations" do
  before do
    Rails.application.load_tasks unless Rake::Task.task_defined?("tillbell:backfill_cancellations")
    Rake::Task["tillbell:backfill_cancellations"].reenable
  end

  it "records the cancellation of older subscriptions without emitting events", :aggregate_failures do
    user = User.create!(email: "ada@example.com")
    google = create_google_play_subscription(user, state: "SUBSCRIPTION_STATE_CANCELED", canceled_at: Time.utc(2026, 12, 10), cancel_reason: "CANCEL_SURVEY_REASON_OTHERS")
    google.update_columns(data: google.data.except("canceled_at", "cancel_reason"))
    signed = Time.zone.parse("2026-11-28 12:00:00")
    apple = travel_to(signed) { create_app_store_subscription(user, original_transaction_id: "9", renewal_info: app_store_renewal_info(auto_renew: false)) }
    apple.update_columns(data: apple.data.except("canceled_at"))
    renewing = create_app_store_subscription(user, original_transaction_id: "10", renewal_info: app_store_renewal_info)
    create_google_play_subscription(user)

    events = tillbell_events { expect { Rake::Task["tillbell:backfill_cancellations"].invoke }.to output(/2 subscription\(s\) updated/).to_stdout }

    expect(events).to be_empty
    expect(google.reload).to have_attributes(canceled_at: "2026-12-10T00:00:00Z", cancel_reason: "CANCEL_SURVEY_REASON_OTHERS")
    expect(apple.reload.canceled_at).to eq(signed.iso8601)
    expect(renewing.reload.canceled_at).to be_nil

    Rake::Task["tillbell:backfill_cancellations"].reenable
    expect { Rake::Task["tillbell:backfill_cancellations"].invoke }.to output(/0 subscription\(s\) updated/).to_stdout
  end
end
