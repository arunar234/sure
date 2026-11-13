class AmazonPageCapture < ApplicationRecord
  KINDS = {
    "payments" => %r{/cpe/yourpayments/transactions},
    "orders" => %r{/your-orders/orders|/gp/css/order-history|/gp/your-account/order-history},
    "gift_card" => %r{/gp/css/gc/balance|/gc/balance}
  }.freeze

  belongs_to :amazon_account

  def self.kind_for(url)
    KINDS.find { |_, pattern| url.to_s.match?(pattern) }&.first || "other"
  end

  def parser
    case kind
    when "payments" then AmazonAccount::PaymentsPageParser
    when "orders" then AmazonAccount::OrdersPageParser
    when "gift_card" then AmazonAccount::GiftCardPageParser
    end
  end

  def parse!
    return update!(parsed_at: Time.current, parse_error: nil) unless parser

    result = parser.new(amazon_account, html).import!
    update!(parsed_at: Time.current, parse_error: nil, records_found: result.found, records_new: result.created)
  rescue StandardError => e
    update!(parsed_at: Time.current, parse_error: "#{e.class}: #{e.message}".truncate(250))
  end
end
