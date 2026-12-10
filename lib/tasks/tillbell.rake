namespace :tillbell do
  desc "Check the Tillbell configuration. ONLINE=1 also asks Google; PLANS=premium:monthly,premium:yearly checks those plans exist."
  task check: :environment do
    icons = { ok: "OK  ", warn: "WARN", fail: "FAIL" }
    online = !%w[0 false no].include?(ENV["ONLINE"].to_s.strip.downcase) && ENV["ONLINE"].present?
    plans = ENV["PLANS"].to_s.split(",").map(&:strip).reject(&:empty?)
    check = Tillbell::Check.new(online: online, plans: plans.presence || Tillbell.plans)

    check.call.each do |result|
      puts "#{icons.fetch(result.status)} #{result.label}#{": #{result.detail}" if result.detail}"
    end
    puts "\nGoogle was not asked: run again with ONLINE=1 to check the key, its rights and your subscriptions." unless online

    abort "\nSomething will not work: see the README, \"Google Play setup\"." unless check.ok?
    puts "\nEverything is in place."
  end

  # Subscriptions saved before 0.11 have no +canceled_at+ nor +cancel_reason+: Google Play ones
  # get them from the stored answer of Google, exact; App Store ones that stopped renewing get the
  # signing date of their last renewal information, which is the cancellation or a later
  # notification. The renewal information is not stored, so a renewal Apple stopped itself cannot
  # be told apart and is dated too. Writes the columns directly, so no event fires and
  # +updated_at+ is kept. A row that fails is reported and skipped, and the task can run again.
  desc "Record canceled_at and cancel_reason on subscriptions saved before Tillbell 0.11. Idempotent, emits no event."
  task backfill_cancellations: :environment do
    updated = 0
    failures = 0
    Pay::GooglePlay::Subscription.find_each do |subscription|
      subscription.assign_attributes(Pay::GooglePlay::Subscription.cancellation_from(subscription.object))
      next unless subscription.changed?

      subscription.update_columns(data: subscription.data)
      updated += 1
    rescue ArgumentError => error
      failures += 1
      puts "FAIL #{subscription.token_digest}: #{error.message}"
    end
    Pay::AppStore::Subscription.find_each do |subscription|
      next unless subscription.auto_renewing == false && subscription.canceled_at.blank? && subscription.renewal_signed_ms.present?

      subscription.canceled_at = Tillbell::AppStore.time(subscription.renewal_signed_ms.to_i).utc.iso8601
      subscription.update_columns(data: subscription.data)
      updated += 1
    end
    puts "#{updated} subscription(s) updated."
    abort "#{failures} subscription(s) failed; fix them and run the task again." if failures.positive?
  end

  namespace :app_store do
    desc "Save the charges of past App Store payments, read from Apple. Idempotent. Needs config.apple.issuer_id, key_id and private_key."
    task backfill_charges: :environment do
      failures = 0
      Pay::AppStore::Subscription.find_each do |subscription|
        saved = Tillbell::AppStore.backfill_charges(subscription)
        puts "OK   #{subscription.token_digest}: #{saved} charge(s)"
      rescue Tillbell::Error => error
        failures += 1
        puts "FAIL #{subscription.token_digest}: #{error.message}"
      end
      abort "\n#{failures} subscription(s) failed; run the task again once fixed." if failures.positive?
    end
  end
end
