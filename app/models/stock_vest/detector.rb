# Finds past vests in brokerage activity. Fidelity books one as shares
# "bought" at $0 with RSU in the name, and the tax taken as "JOURNALED RSU"
# cash entries over the next few days.
class StockVest::Detector
  TAX_WINDOW = 4.days

  def initialize(family)
    @family = family
  end

  # Returns how many vests were new.
  def run!
    trades = vest_trades
    created = 0
    trades.each do |trade|
      vest = @family.stock_vests.find_or_initialize_by(symbol: trade.security.ticker, vests_on: trade.entry.date, shares: trade.qty)
      next if vest.persisted? && vest.source == "detected" && vest.price && vest.tax_withheld

      created += 1 if vest.new_record?
      vest.update!(source: "detected", price: vest.price || price_on(trade.security, trade.entry.date), tax_withheld: vest.tax_withheld || tax_for(trade, trades))
    end
    created
  end

  private
    def vest_trades
      Trade.joins(entry: :account).includes(:security, :entry)
           .where(accounts: { family_id: @family.id }).where("trades.qty > 0 AND trades.price = 0")
           .where("entries.name ~* ?", '\mRSU').order("entries.date").to_a
    end

    def price_on(security, date)
      security.prices.where(date: (date - 4.days)..date).order(date: :desc).pick(:price)
    end

    # The tax entries name no shares, so they belong to the vest just before
    # them. Two vests on one day would share them, so neither claims any.
    def tax_for(trade, trades)
      entry = trade.entry
      same_account = trades.select { |t| t.entry.account_id == entry.account_id }
      return nil if same_account.count { |t| t.entry.date == entry.date } > 1

      following = same_account.map { |t| t.entry.date }.select { |date| date > entry.date }.min
      last_day = [ entry.date + TAX_WINDOW, following && following - 1.day ].compact.min
      withheld = Entry.where(account_id: entry.account_id, entryable_type: "Transaction", date: entry.date..last_day)
                      .where("name ILIKE ?", "%JOURNALED RSU%").sum(:amount)
      withheld.positive? ? withheld : nil
    end
end
