# Keeps a metal account's balance equal to the value of its items: a
# reconciliation valuation each week since the first purchase, on each
# purchase date, and today, each priced at that day's spot price.
class MetalItem::Valuer
  HISTORY_STEP = 7.days

  attr_reader :account, :metal

  def initialize(account, metal)
    @account = account
    @metal = metal
  end

  # Rewrites the whole history, after items are added, changed or removed.
  def rebuild!
    items = account.metal_items.to_a
    start = items.map(&:bought_on).min
    security.import_provider_prices(start_date: (start || Date.current) - 7.days, end_date: Date.current) if start

    Account.transaction do
      reconciliations.destroy_all
      if start
        anchor_opening_balance(start - 1.day)
        history_dates(start, items).each { |date| write(date, value_on(date, items)) }
      end
    end
    account.sync_later
  end

  # Refreshes today's value at the latest price.
  def refresh_today!
    items = account.metal_items.to_a
    return if items.empty?

    security.import_provider_prices(start_date: Date.current - 3.days, end_date: Date.current)
    value = value_on(Date.current, items)
    return if value.nil?

    entry = reconciliations.find_by(date: Date.current)
    return if entry&.amount == value

    write(Date.current, value)
    account.sync_later
  end

  def spot_price(date = Date.current)
    security.prices.where(date: ..date).order(date: :desc).pick(:price)
  end

  private
    def security
      @security ||= MetalItem.security_for(metal)
    end

    def reconciliations
      account.entries.where(entryable_type: "Valuation", entryable_id: Valuation.where(kind: "reconciliation").select(:id))
    end

    def history_dates(start, items)
      dates = []
      date = start
      while date < Date.current
        dates << date
        date += HISTORY_STEP
      end
      (dates + items.map(&:bought_on) + [ Date.current ]).uniq.sort
    end

    def value_on(date, items)
      price = spot_price(date)
      return nil unless price

      items.select { |item| item.bought_on <= date }.sum { |item| item.value_at(price) }
    end

    def write(date, value)
      return if value.nil?

      entry = reconciliations.find_by(date: date)
      if entry
        entry.update!(amount: value)
      else
        account.entries.create!(
          date: date,
          name: Valuation.build_reconciliation_name(account.accountable_type),
          amount: value,
          currency: account.currency,
          entryable: Valuation.new(kind: "reconciliation")
        )
      end
    end

    def anchor_opening_balance(date)
      Account::OpeningBalanceManager.new(account).set_opening_balance(balance: 0, date: date)
    end
end
