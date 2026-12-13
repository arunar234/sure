class MetalRevalueJob < ApplicationJob
  queue_as :scheduled

  # Moves each metal account to today's spot price.
  def perform
    MetalItem.distinct.pluck(:account_id, :metal).each do |account_id, metal|
      account = Account.find_by(id: account_id)
      MetalItem::Valuer.new(account, metal).refresh_today! if account
    rescue StandardError => e
      Rails.logger.warn("Metal revalue failed for account #{account_id}: #{e.message}")
    end
  end
end
