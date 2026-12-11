class PlaidAccount::Investments::HoldingsProcessor
  def initialize(plaid_account, security_resolver:, freshest_prices: nil)
    @plaid_account = plaid_account
    @security_resolver = security_resolver
    @freshest_prices = freshest_prices || PlaidAccount::Investments::FreshestPrices.new(plaid_account, security_resolver: security_resolver)
  end

  def process
    resolved = holdings.map { |h| [ h, security_resolver.resolve(plaid_security_id: h["security_id"]) ] }
    newest = resolved.to_h { |h, r| [ h.object_id, freshest_prices.for(h, resolved: r) ] }

    # One date for the whole snapshot: the portfolio is read from the provider
    # holdings on the latest date, so a holding dated a day earlier (one whose
    # newest price is older) would drop out of it. Each keeps its own price.
    snapshot_date = newest.values.compact.map(&:date).reject { |d| d > Date.current }.max

    resolved.each do |plaid_holding, resolved_security_result|
      next unless resolved_security_result.security.present?

      security = resolved_security_result.security

      # Parse quantity and price into BigDecimal for proper arithmetic
      quantity_bd = parse_decimal(plaid_holding["quantity"])
      # Newest of Plaid's institution price, Plaid's close price and the market price
      freshest = newest[plaid_holding.object_id]
      price_bd = freshest&.amount || parse_decimal(plaid_holding["institution_price"])

      # Skip if essential values are missing
      next if quantity_bd.nil? || price_bd.nil?

      # Compute amount using BigDecimal arithmetic to avoid floating point drift
      amount_bd = quantity_bd * price_bd

      # Normalize date - handle string, Date, or nil
      holding_date = snapshot_date || parse_date(plaid_holding["institution_price_as_of"]) || Date.current

      # Plaid reports the position's total cost basis; holdings store it per share.
      total_cost = parse_decimal(plaid_holding["cost_basis"])
      cost_per_share = (total_cost / quantity_bd if total_cost&.positive? && quantity_bd.positive?)

      import_adapter.import_holding(
        security: security,
        quantity: quantity_bd,
        amount: amount_bd,
        cost_basis: cost_per_share,
        # The brokerage has every lot; Plaid's trade history covers 2 years.
        authoritative_cost_basis: true,
        currency: plaid_holding["iso_currency_code"] || account.currency,
        date: holding_date,
        price: price_bd,
        account_provider_id: plaid_account.account_provider&.id,
        source: "plaid",
        delete_future_holdings: false  # Plaid doesn't allow holdings deletion
      )
    end
  end

  private
    attr_reader :plaid_account, :security_resolver, :freshest_prices

    def import_adapter
      @import_adapter ||= Account::ProviderImportAdapter.new(account)
    end

    def account
      plaid_account.current_account
    end

    def holdings
      plaid_account.raw_holdings_payload&.[]("holdings") || []
    end

    def parse_decimal(value)
      return nil if value.nil?

      case value
      when BigDecimal
        value
      when String
        BigDecimal(value)
      when Numeric
        BigDecimal(value.to_s)
      else
        nil
      end
    rescue ArgumentError => e
      Rails.logger.error("Failed to parse Plaid holding decimal value: #{value.inspect} - #{e.message}")
      nil
    end

    def parse_date(date_value)
      return nil if date_value.nil?

      case date_value
      when Date
        date_value
      when String
        Date.parse(date_value)
      when Time, DateTime
        date_value.to_date
      else
        nil
      end
    rescue ArgumentError, TypeError => e
      Rails.logger.error("Failed to parse Plaid holding date: #{date_value.inspect} - #{e.message}")
      nil
    end
end
