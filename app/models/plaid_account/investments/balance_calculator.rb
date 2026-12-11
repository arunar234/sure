# Plaid Investment balances have a ton of edge cases.  This processor is responsible
# for deriving "brokerage cash" vs. "total value" based on Plaid's reported balances and holdings.
class PlaidAccount::Investments::BalanceCalculator
  NegativeCashBalanceError = Class.new(StandardError)
  NegativeTotalValueError = Class.new(StandardError)

  def initialize(plaid_account, security_resolver:, freshest_prices: nil)
    @plaid_account = plaid_account
    @security_resolver = security_resolver
    @freshest_prices = freshest_prices || PlaidAccount::Investments::FreshestPrices.new(plaid_account, security_resolver: security_resolver)
  end

  def balance
    total_value = total_investment_account_value

    if total_value.negative?
      Sentry.capture_exception(
        NegativeTotalValueError.new("Total value is negative for plaid investment account"),
        level: :warning
      )
    end

    total_value
  end

  # Plaid considers "brokerage cash" and "cash equivalent holdings" to all be part of "cash balance"
  #
  # Internally, we DO NOT.  Sure clearly distinguishes between "brokerage cash" vs. "holdings (i.e. invested cash)"
  # For this reason, we must manually calculate the cash balance based on "total value" and "holdings value"
  # See PlaidAccount::Investments::SecurityResolver for more details.
  def cash_balance
    cash_balance = calculate_investment_brokerage_cash

    if cash_balance.negative?
      Sentry.capture_exception(
        NegativeCashBalanceError.new("Cash balance is negative for plaid investment account"),
        level: :warning
      )
    end

    cash_balance
  end

  private
    attr_reader :plaid_account, :security_resolver, :freshest_prices

    def holdings
      plaid_account.raw_holdings_payload&.dig("holdings") || []
    end

    # Plaid's total less the holdings at Plaid's prices. Fidelity (at least)
    # prices the total and the holdings at different moments, so on a volatile
    # day this residue swings above and below zero with no cash in the account.
    # Plaid's available balance is the cash that's really there: when the
    # residue falls outside 0..available, it's the mismatch, not cash.
    def calculate_investment_brokerage_cash
      reported = plaid_account.current_balance || plaid_account.available_balance
      return reported if reported.nil?

      residue = reported - institution_holdings_value
      available = plaid_account.available_balance
      return residue if plaid_account.current_balance.nil? || true_holdings.empty?
      # Margin: Plaid reports the debit as a negative available balance.
      return residue if available&.negative?
      # Without an available balance there's nothing to check a positive residue
      # against, but cash is never negative outside margin.
      return [ residue, 0.to_d ].max if available.nil?

      residue.clamp(0.to_d, available.to_d)
    end

    # Plaid's `current_balance` is the "total account value" (Plaid guarantees `current_balance`
    # AND/OR `available_balance`), but it is priced like the holdings, which can trail the market.
    # Holdings with a newer price (see FreshestPrices) move the total by the difference.
    # Holdings at their newest price plus the brokerage cash. When Plaid's
    # total and holdings agree this equals the total moved by any repricing.
    def total_investment_account_value
      reported = plaid_account.current_balance || plaid_account.available_balance
      return reported if reported.nil?

      true_holdings_value + calculate_investment_brokerage_cash
    end

    def institution_holdings_value
      true_holdings.sum { |h, _| h["quantity"].to_d * h["institution_price"].to_d }
    end

    # Plaid holdings at their newest price, LESS "brokerage cash" holdings (that we've manually identified)
    def true_holdings_value
      true_holdings.sum do |h, resolved|
        price = freshest_prices.for(h, resolved: resolved)&.amount || h["institution_price"]
        h["quantity"].to_d * price.to_d
      end
    end

    # True holdings are holdings *less* Plaid's "pseudo-securities" (e.g. `CUR:USD` brokerage cash "holding"),
    # as [holding, resolver result] pairs so each security is resolved once.
    def true_holdings
      @true_holdings ||= holdings
        .map { |h| [ h, security_resolver.resolve(plaid_security_id: h["security_id"]) ] }
        .reject { |_, resolved| resolved.brokerage_cash? }
    end
end
