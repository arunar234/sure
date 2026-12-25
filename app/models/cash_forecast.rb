# What the family's cash accounts are likely to hold over the coming weeks:
# today's balance, less card bills and tracked bills as they fall due, plus and
# minus whatever has been repeating in those accounts. Everyday spending is
# left out, so the real balance will run lower than this.
class CashForecast
  DAYS = 7..90
  DEFAULT_DAYS = 45

  # amount is signed: positive is money in.
  Event = Data.define(:key, :date, :name, :amount, :kind, :account_id, :logo_url, :seen, :last_date)

  def initialize(family, user:, days: DEFAULT_DAYS, today: family.local_date)
    @family = family
    @user = user
    @days = days.to_i.clamp(DAYS.min, DAYS.max)
    @today = today
  end

  def as_json(*)
    {
      currency: family.currency, today: today, days: days,
      balance: cash_accounts.sum { |account| convert(account.balance, account.currency) }.to_f,
      accounts: cash_accounts.map { |account| { id: account.id, name: account.name, balance: account.balance.to_f, currency: account.currency } },
      events: events.map { |event| event.to_h.merge(amount: event.amount.to_f.round(2)) },
      cards_without_bill: cards_without_bill.map(&:name)
    }
  end

  def events
    @events ||= (card_events + bill_events + pattern_events).sort_by { |event| [ event.date, event.amount ] }
  end

  private
    attr_reader :family, :user, :days, :today

    def horizon
      today + days
    end

    def accounts
      @accounts ||= Account.where(id: family.accounts.visible.included_in_finances_for(user).select(:id)).order(:name).to_a
    end

    def cash_accounts
      accounts.select { |account| account.accountable_type == "Depository" && !account.exclude_from_net_worth }
    end

    def cards
      accounts.select { |account| account.accountable_type == "CreditCard" }
    end

    # The bill each card has out now. One already late is owed today.
    def card_events
      cards.filter_map do |card|
        details = CreditCard::StatementDetails.for(card)
        owed = details&.statement_remaining || details&.minimum_payment
        next unless details&.due_date && owed&.positive? && details.due_date <= horizon

        event(key: "card:#{card.id}", date: [ details.due_date, today ].max, name: card.name, amount: -convert(owed, card.currency), kind: "card", account_id: card.id)
      end
    end

    # Cards that owe money but whose bank doesn't share the bill.
    def cards_without_bill
      cards.select { |card| card.balance.positive? && CreditCard::StatementDetails.for(card)&.due_date.nil? }
    end

    # Bills paid by card reach cash through the card's own bill.
    def tracked
      @tracked ||= family.recurring_transactions.active.accessible_by(user).where(destination_account_id: nil)
                         .includes(:account, :merchant).reject { |series| series.account&.accountable_type == "CreditCard" }
    end

    def bill_events
      tracked.flat_map do |series|
        due = series.recurring_occurrences.open_status.due_between(today, horizon).map { |occurrence| [ occurrence.due_on, occurrence.resolved_expected_amount ] }
        due = [ [ series.next_expected_date, series.amount.abs ] ] if due.empty? && series.next_expected_date&.between?(today, horizon)
        due.map do |date, amount|
          event(key: "bill:#{series.id}", date: date, name: series.display_name, amount: convert(series.amount.negative? ? amount : -amount, series.currency), kind: "bill", account_id: series.account_id, logo_url: series.merchant.try(:logo_url))
        end
      end
    end

    def pattern_events
      known = tracked.map { |series| Pattern.key_for(series.name.presence || series.display_name) }
      Pattern.find_in(cash_accounts, today: today).reject { |pattern| known.include?(pattern.key) }.flat_map do |pattern|
        pattern.dates(today, horizon).map do |date|
          event(key: "pattern:#{pattern.direction}:#{pattern.key}", date: date, name: pattern.name, amount: convert(-pattern.amount, pattern.currency), kind: "pattern", account_id: pattern.account_id, logo_url: pattern.logo_url, seen: pattern.seen, last_date: pattern.last_date)
        end
      end
    end

    def event(account_id: nil, logo_url: nil, seen: nil, last_date: nil, **attributes)
      Event.new(account_id: account_id, logo_url: logo_url.presence, seen: seen, last_date: last_date, **attributes)
    end

    def convert(amount, currency)
      return amount if currency == family.currency

      Money.new(amount, currency).exchange_to(family.currency, fallback_rate: 1).amount
    end
end
