# Plaid prices each holding with `institution_price`, dated `institution_price_as_of`,
# which can trail the market by a trading day or more. The same payload carries the
# security's `close_price` (often a day newer), and the market data provider may
# have something newer still, such as today's intraday price. For each holding this
# picks the newest of the three; on a tie Plaid's institution price wins, so Plaid's
# figure is used whenever it is current.
class PlaidAccount::Investments::FreshestPrices
  Price = Data.define(:amount, :date, :source)

  def initialize(plaid_account, security_resolver:, today: Date.current)
    @plaid_account = plaid_account
    @security_resolver = security_resolver
    @today = today
  end

  # The newest known price for a Plaid holding, or nil if Plaid gave no price.
  # `resolved` is the holding's SecurityResolver result, when the caller has it.
  def for(holding, resolved: nil)
    institution = institution_price(holding)
    return nil unless institution

    [ institution, close_price(holding), market_price(holding, resolved) ]
      .compact
      .reject { |price| price.date > today }
      .each_with_index
      .max_by { |price, index| [ price.date, -index ] }
      &.first || institution
  end

  # How much the holding's value moves when repriced from Plaid's institution
  # price to the newest price.
  def value_change(holding, resolved: nil)
    newest = self.for(holding, resolved: resolved)
    institution = institution_price(holding)
    return 0.to_d unless newest && institution

    decimal(holding["quantity"]).to_d * (newest.amount - institution.amount)
  end

  private
    attr_reader :plaid_account, :security_resolver, :today

    def institution_price(holding)
      amount = decimal(holding["institution_price"])
      return nil unless amount

      date = parse_date(holding["institution_price_as_of"]) || parse_date(holding["institution_price_datetime"]) || today
      Price.new(amount:, date:, source: "plaid")
    end

    def close_price(holding)
      security = securities_by_id[holding["security_id"]]
      # A security Plaid can't price itself (e.g. Fidelity's "AMAZON.RSU") may
      # name a proxy that it does price (AMZN); use the proxy's close then.
      security = proxy_for(security) if security && security["close_price"].nil?
      return nil unless security && same_currency?(security["iso_currency_code"], holding)

      amount = decimal(security["close_price"])
      date = parse_date(security["close_price_as_of"])
      return nil unless amount&.positive? && date

      Price.new(amount:, date:, source: "plaid_close")
    end

    def market_price(holding, resolved)
      resolved ||= security_resolver.resolve(plaid_security_id: holding["security_id"])
      return nil if resolved.brokerage_cash?

      security = resolved.security
      if security.nil? || security.offline?
        proxy = proxy_for(securities_by_id[holding["security_id"]])
        security = proxy && security_resolver.resolve(plaid_security_id: proxy["security_id"]).security
      end
      return nil if security.nil? || security.offline?

      price = security.prices.where(date: ..today).order(date: :desc).first
      return nil unless price&.price&.positive? && same_currency?(price.currency, holding)

      Price.new(amount: price.price.to_d, date: price.date, source: "market")
    end

    def proxy_for(security)
      proxy_id = security&.dig("proxy_security_id")
      proxy_id.present? ? securities_by_id[proxy_id] : nil
    end

    def same_currency?(currency, holding)
      holding_currency = holding["iso_currency_code"].presence || plaid_account.currency.presence || "USD"
      currency.blank? || currency == holding_currency
    end

    def securities_by_id
      @securities_by_id ||= (plaid_account.raw_holdings_payload&.dig("securities") || []).index_by { |s| s["security_id"] }
    end

    def decimal(value)
      return nil if value.nil?

      BigDecimal(value.to_s)
    rescue ArgumentError
      nil
    end

    def parse_date(value)
      return nil if value.blank?
      return value.to_date if value.respond_to?(:to_date) && !value.is_a?(String)

      Date.parse(value.to_s)
    rescue ArgumentError, TypeError
      nil
    end
end
