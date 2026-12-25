# One month told as a short story: what came in and went out, where it went,
# the biggest purchases, the place visited most and what net worth did.
# Totals are the same ones the cash flow and spending reports show.
class MonthlyRecap
  TOP = 5

  def initialize(family, user:, month:, today: family.local_date)
    raise ArgumentError, "month must be a first day that isn't in the future" unless month.day == 1 && month <= today

    @family = family
    @user = user
    @month = month
    @today = today
    @period = Period.custom(start_date: month, end_date: [ month.end_of_month, today ].min)
    @statement = IncomeStatement.new(family, user: user)
  end

  def as_json(*)
    flow = IncomeStatement::CashFlow.new(statement, month: month, as_of: today).as_json
    {
      month: month, finished: month.end_of_month < today, currency: family.currency,
      first_month: history_start&.beginning_of_month || month,
      income: flow[:income].to_f, spent: flow[:spending].to_f, saved: flow[:net_savings].to_f,
      previous_spent: flow.dig(:spending_comparison, :comparison_total).to_f,
      normal_spent: comparison.normal_total&.to_f,
      purchases: bought.size,
      categories: comparison.rows.select { |row| row.total.positive? }.first(TOP).map { |row| { id: row.category.id, name: row.category.name, color: row.category.color, total: row.total.to_f, normal: row.normal&.to_f } },
      biggest: bought.max_by(TOP) { |entry| entry.amount }.map { |entry| purchase_json(entry) },
      favorite: favorite,
      busiest_day: bought.group_by(&:date).transform_values { |entries| entries.sum(&:amount).to_f }.max_by(&:last)&.then { |date, total| { date: date, total: total } },
      quiet_days: period.date_range.count - bought.map(&:date).uniq.size,
      net_worth: net_worth,
      unconfirmed_transfers: spending.count { |entry| entry.entryable.transfer&.pending? },
      unsorted: { count: unsorted.size, total: unsorted.sum(&:amount).to_f }
    }
  end

  private
    attr_reader :family, :user, :month, :today, :period, :statement

    def history_start
      @history_start ||= IncomeStatement::SpendingComparison.history_start(statement)
    end

    def comparison
      @comparison ||= IncomeStatement::SpendingComparison.new(statement, period: Period.custom(start_date: month, end_date: month.end_of_month), history_start: history_start, as_of: today)
    end

    # The purchases behind the total, filtered as the reports filter them.
    def spending
      @spending ||= family.entries.joins("JOIN transactions ON transactions.id = entries.entryable_id")
        .where(account_id: statement.eligible_accounts.select(:id), entryable_type: "Transaction", excluded: false, date: period.date_range, currency: family.currency)
        .merge(Transaction.excluding_pending)
        .where.not(transactions: { kind: family.analytics_excluded_kinds })
        .where("entries.amount > 0").includes(:account, entryable: [ :merchant, :transfer_as_inflow, :transfer_as_outflow ]).to_a
    end

    # Without loan payments, investing and money that seems to have moved
    # between accounts, which the totals count until someone says otherwise.
    def bought
      @bought ||= spending.reject { |entry| entry.entryable.transfer? || entry.entryable.transfer }
    end

    def unsorted
      @unsorted ||= bought.select { |entry| entry.entryable.category_id.nil? }
    end

    def purchase_json(entry)
      merchant = entry.entryable.merchant
      { transaction_id: entry.entryable_id, name: merchant&.name.presence || entry.name, logo_url: merchant.try(:logo_url).presence, amount: entry.amount.to_f, date: entry.date, account: entry.account.name }
    end

    # Where they went most often, when that was more than once or twice.
    def favorite
      name, visits = bought.group_by { |entry| entry.entryable.merchant&.name.presence || entry.name }.max_by { |_, entries| [ entries.size, entries.sum(&:amount) ] }
      return if visits.nil? || visits.size < 3

      { name: name, logo_url: visits.first.entryable.merchant.try(:logo_url).presence, count: visits.size, total: visits.sum(&:amount).to_f }
    end

    def net_worth
      values = BalanceSheet.new(family, user: user).net_worth_series(period: period).values.map { |value| { date: value.date, value: value.value.amount.to_f } }
      return if values.size < 2

      { start: values.first[:value], end: values.last[:value], values: values }
    end
end
