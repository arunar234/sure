# What a year looked like for taxes: sales with their gain, dividends,
# interest, stock vests and spending. A worksheet to check against the 1099s
# and W-2, which stay the record: brokers know lots and wash sales, this
# doesn't.
class TaxYear
  CASH_FUNDS = %w[SPAXX FDRXX FZFXX SWVXX VMFXX].freeze
  # Accounts whose activity isn't on your own return. The bank's subtype alone
  # isn't enough: a 401(k)'s BrokerageLink arrives as a plain brokerage.
  SHELTERED_NAME = /401\s?\(?k|brokeragelink|\bira\b|\broth\b|\bhsa\b|\b529\b|\butma\b|\bugma\b|minors/i

  Sale = Data.define(:date, :account, :symbol, :quantity, :proceeds, :cost, :cost_source) do
    def gain
      cost && proceeds - cost
    end
  end
  Item = Data.define(:date, :account, :name, :amount)

  attr_reader :family, :user, :year

  # account_ids limits which investment accounts count; nil takes the taxable ones.
  def initialize(family, user:, year:, account_ids: nil)
    @family = family
    @user = user
    @year = year.to_i
    @account_ids = account_ids
  end

  def period
    Date.new(year)..Date.new(year).end_of_year
  end

  def investment_accounts
    @investment_accounts ||= family.accounts.accessible_by(user).where(accountable_type: %w[Investment Crypto]).includes(:accountable).alphabetically.to_a
  end

  def self.taxable?(account)
    return false if account.name.match?(SHELTERED_NAME)

    !account.accountable.respond_to?(:tax_treatment) || account.accountable.tax_treatment == :taxable
  end

  def included_accounts
    @included_accounts ||= investment_accounts.select { |account| @account_ids ? @account_ids.include?(account.id) : self.class.taxable?(account) }
  end

  def sales
    @sales ||= begin
      trades = Trade.joins(:entry).includes(:security, entry: :account)
                    .where(entries: { account_id: included_accounts.map(&:id), date: period }).where("trades.qty < 0 AND trades.price > 0")
                    .order("entries.date")
      trades.reject { |trade| trade.security.ticker.in?(CASH_FUNDS) }.map { |trade| sale_from(trade) }
    end
  end

  # Gains only where the cost is known; the rest are listed, not guessed.
  def known_gain
    sales.filter_map(&:gain).sum
  end

  def sales_without_cost
    sales.select { |sale| sale.cost.nil? }
  end

  def dividends
    @dividends ||= investment_income(/dividend/i)
  end

  def interest
    @interest ||= investment_income(/interest/i) + bank_interest
  end

  # Tax taken from dividends and interest, not from vests.
  def withheld
    @withheld ||= income_entries.select { |entry| entry.name.match?(/tax withheld/i) }.map { |entry| item(entry, entry.amount) }
  end

  def vests
    @vests ||= family.stock_vests.where(vests_on: period, source: %w[detected manual]).where(vests_on: ..Date.current).order(:vests_on).to_a
  end

  # [ [ category name, net spent ], ... ] largest first
  def spending
    @spending ||= IncomeStatement.new(family, user: user).expense_totals(period: Period.custom(start_date: period.first, end_date: period.last))
                                 .category_totals.reject { |total| total.category.subcategory? || total.total.zero? }
                                 .map { |total| [ total.category.name, total.total ] }.sort_by { |_, total| -total }
  end

  # Transactions carrying a tag with "tax" in its name, for deductions.
  def tagged
    @tagged ||= Entry.joins("JOIN taggings ON taggings.taggable_id = entries.entryable_id AND taggings.taggable_type = 'Transaction' JOIN tags ON tags.id = taggings.tag_id")
                     .where(entryable_type: "Transaction", account_id: family.accounts.accessible_by(user).select(:id), date: period)
                     .where("tags.name ILIKE '%tax%'").includes(:account).distinct.order(:date).map { |entry| item(entry, entry.amount) }
  end

  private
    def sale_from(trade)
      entry = trade.entry
      proceeds = trade.price * trade.qty.abs - trade.fee.to_d
      cost, source = cost_of(trade)
      Sale.new(date: entry.date, account: entry.account.name, symbol: trade.security.ticker, quantity: trade.qty.abs, proceeds: proceeds.round(2), cost: cost&.round(2), cost_source: source)
    end

    # Brokers report a cost of 0 when they don't share it, which would make
    # the whole sale a gain. Shares sold the day they vest cost their value
    # that day, already taxed as pay; anything else without a cost is unknown.
    def cost_of(trade)
      if (vest = same_day_vest(trade))
        return [ vest.price * trade.qty.abs, "vest" ] if vest.price
      end

      gain = trade.realized_gain_loss
      return [ nil, nil ] unless gain && gain.previous.amount.positive?

      [ gain.previous.amount, "average" ]
    end

    def same_day_vest(trade)
      vests_by_day[[ trade.security.ticker, trade.entry.date ]]&.find { |vest| vest.shares >= trade.qty.abs }
    end

    def vests_by_day
      @vests_by_day ||= family.stock_vests.where(vests_on: period).group_by { |vest| [ vest.symbol, vest.vests_on ] }
    end

    def income_entries
      @income_entries ||= Entry.where(account_id: included_accounts.map(&:id), entryable_type: "Transaction", date: period).where("name ~* 'dividend|interest|tax withheld'")
                               .includes(:account).order(:date).to_a
    end

    def investment_income(pattern)
      income_entries.select { |entry| entry.amount.negative? && entry.name.match?(pattern) && !entry.name.match?(/reinvest|tax withheld/i) }.map { |entry| item(entry, -entry.amount) }
    end

    def bank_interest
      Entry.joins(:account).where(accounts: { id: family.accounts.accessible_by(user).where(accountable_type: "Depository").select(:id) }, entryable_type: "Transaction", date: period)
           .where("entries.amount < 0 AND entries.name ~* '\\minterest\\M'").includes(:account).order(:date).map { |entry| item(entry, -entry.amount) }
    end

    def item(entry, amount)
      Item.new(date: entry.date, account: entry.account.name, name: entry.name, amount: amount.round(2))
    end
end
