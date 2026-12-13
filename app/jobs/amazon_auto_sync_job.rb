class AmazonAutoSyncJob < ApplicationJob
  queue_as :scheduled

  # With an account, syncs just that one (after the app saves a session or
  # asks for a refresh); otherwise every account that can be synced.
  def perform(amazon_account = nil)
    accounts = amazon_account ? [ amazon_account ] : AmazonAccount.auto_syncable.to_a
    accounts.each do |account|
      next unless account.auto_sync_enabled?

      account.auto_sync!
    end
  end
end
