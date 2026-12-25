# Everything invested, as one list: each security added up across accounts,
# with what it made in total and today. For the app's Investments screen.
class InvestmentStatement::Overview
  def initialize(family, user:)
    @family = family
    @user = user
    @statement = InvestmentStatement.new(family, user: user)
  end

  def as_json(*)
    {
      currency: family.currency,
      value: statement.portfolio_value.to_f,
      cash: [ statement.portfolio_value - rows.sum { |row| row.amount.amount }, 0 ].max.to_f,
      gain: trend_json(statement.unrealized_gains_trend),
      day: trend_json(statement.day_change),
      as_of: statement.current_holdings.map(&:date).max,
      positions: rows.map { |row| position_json(row) },
      accounts: statement.allocation_by(:account).map { |segment| { id: segment.id, name: segment.name, value: segment.amount.amount.to_f, weight: segment.weight.to_f } },
      not_counted: not_counted.map { |account| { id: account.id, name: account.name, value: account.balance.to_f, currency: account.currency } }
    }
  end

  private
    attr_reader :family, :user, :statement

    def rows
      @rows ||= statement.holdings_table_rows
    end

    # Invested money left out of reports or net worth, such as unvested shares:
    # named so the total can be squared with the accounts list.
    def not_counted
      Account.where(id: family.accounts.visible.accessible_by(user).select(:id))
             .where(accountable_type: %w[Investment Crypto])
             .where.not(id: statement.investment_accounts.map(&:id))
             .where.not(balance: 0).order(balance: :desc)
    end

    def position_json(row)
      {
        security_id: row.security.id, ticker: row.ticker, name: row.name,
        kind: row.security.cash? ? "cash" : (row.security.crypto? ? "crypto" : "standard"),
        qty: row.qty.to_f, price: row.qty.positive? ? (row.amount.amount / row.qty).to_f : nil,
        value: row.amount.amount.to_f, weight: row.weight.to_f,
        avg_cost: row.avg_cost&.amount&.to_f, gain: trend_json(row.unrealized), day: trend_json(row.day_change),
        cost_incomplete: row.missing_cost_basis,
        accounts: row.positions.sort_by { |holding| -holding.amount }.map { |holding| { id: holding.account_id, name: holding.account.name, qty: holding.qty.to_f, value: holding.amount.to_f, currency: holding.currency } }
      }
    end

    def trend_json(trend)
      return unless trend

      { amount: trend.value.amount.to_f, percent: trend.percent.to_f.finite? ? trend.percent.to_f : nil }
    end
end
