# Looks a family over for anything that needs an alert. Safe to run often:
# each finding has a key, so it is raised once.
class Alert::Scanner
  # Pending charges are re-imported under a new id when they post.
  REPOST_WINDOW = 7.days
  DUE_REMINDERS = [ 3, 1, 0 ].freeze

  def initialize(family)
    @family = family
    @today = family.local_date
  end

  # Returns the alerts that are new.
  def run!
    @raised = []
    large_charges
    card_payments
    bills
    missing_refunds
    broken_connections
    low_balances
    @raised
  end

  private
    attr_reader :family, :today

    def raise_alert(kind, key, title, body, data = {})
      return unless Alert.raise_once!(family: family, kind: kind, key: key, title: title, body: body, data: data)

      @raised << family.alerts.find_by!(dedupe_key: key)
    end

    # The lowest threshold anyone in the family uses; each person's own is
    # applied again when their phone is notified.
    def threshold(key)
      family.users.map { |user| Alert::Settings.for(user)[key].to_d }.min || Alert::Settings::DEFAULTS[key].to_d
    end

    def money(amount, currency)
      Money.new(amount, currency).format
    end

    def large_charges
      entries = family.entries.joins(:account).where(accounts: { status: %w[active draft] }, entryable_type: "Transaction", excluded: false)
                      .where(entries: { created_at: 1.day.ago.., date: (today - 5.days).. })
                      .where("entries.amount >= ?", threshold("large_charge_over"))
                      .preload(:account, entryable: :merchant)
      entries.each do |entry|
        transaction = entry.entryable
        next if transaction.transfer.present? || transaction.transfer? || entry.split_child?
        next if entry.account.accountable_type == "Investment"
        next if already_alerted?(entry)

        name = transaction.merchant&.name || entry.name
        raise_alert("large_charge", "large_charge:#{entry.id}", "#{money(entry.amount, entry.currency)} at #{name}".truncate(80), entry.account.name,
                    { transaction_id: transaction.id, account_id: entry.account_id, amount: entry.amount.to_s("F") })
      end
    end

    def already_alerted?(entry)
      family.alerts.where(kind: "large_charge", created_at: REPOST_WINDOW.ago..)
            .where("data ->> 'account_id' = ? AND data ->> 'amount' = ?", entry.account_id, entry.amount.to_s("F")).exists?
    end

    def card_payments
      family.accounts.where(accountable_type: "CreditCard", status: "active").includes(:accountable, account_providers: :provider).find_each do |account|
        card = CreditCard::StatementDetails.for(account)
        next unless card&.due_date && !card.statement_remaining&.zero?

        amount = card.statement_remaining || card.minimum_payment
        owed = amount ? "#{money(amount, account.currency)} owed" : "Open the app for the amount"
        days = (card.due_date - today).to_i
        data = { account_id: account.id }
        if card.overdue? || days.negative?
          raise_alert("payment_due", "overdue:#{account.id}:#{card.due_date}", "#{account.name} is overdue", owed, data)
        elsif DUE_REMINDERS.include?(days)
          raise_alert("payment_due", "due:#{account.id}:#{card.due_date}:#{days}", "#{account.name} is due #{due_words(days)}", owed, data)
        end
      end
    end

    def bills
      family.recurring_transactions.bills.where(next_expected_date: today + 1.day).includes(:merchant).each do |bill|
        raise_alert("payment_due", "bill:#{bill.id}:#{bill.next_expected_date}", "#{bill.merchant&.name || bill.name} is due tomorrow",
                    "About #{money(bill.expected_amount_avg || bill.amount, bill.currency)}", { recurring_transaction_id: bill.id })
      end
    end

    def missing_refunds
      return unless family.amazon_accounts.exists?

      AmazonAccount::Reconciliation.new(family, today: today).rows_in(:missing).each do |row|
        raise_alert("refund_missing", "refund:#{row.event.id}", "Amazon refund hasn't arrived",
                    "#{money(row.amount, "USD")} refunded #{row.event.occurred_on.strftime("%b %-d")}, not on your card", { destination: "amazon" })
      end
    end

    def broken_connections
      # Keyed by week, so one that stays broken is mentioned again but not nagged about.
      week = today.beginning_of_week
      family.plaid_items.where(status: "requires_update").find_each do |item|
        raise_alert("connection_broken", "connection:#{item.id}:#{week}", "#{item.name} stopped syncing", "Sign in to it again in Bank sync", { destination: "bank_sync" })
      end
      family.amazon_accounts.where(auto_sync_status: %w[signed_out blocked]).find_each do |account|
        raise_alert("connection_broken", "amazon:#{account.id}:#{week}", "Amazon sync is paused", "Open Amazon in the app and tap Sync", { destination: "amazon" })
      end
    end

    # Only when a balance falls through the line, so an account that is always
    # near empty stays quiet.
    def low_balances
      line = threshold("low_balance_under")
      family.accounts.where(accountable_type: "Depository", status: "active").where("balance < ?", line).find_each do |account|
        before = account.balances.where(date: ...today, currency: account.currency).order(date: :desc).pick(:balance)
        next unless before && before >= line

        raise_alert("low_balance", "low:#{account.id}:#{today}", "#{account.name} is down to #{money(account.balance, account.currency)}",
                    "It was #{money(before, account.currency)}", { account_id: account.id, amount: account.balance.to_s("F") })
      end
    end

    def due_words(days)
      { 0 => "today", 1 => "tomorrow" }.fetch(days, "in #{days} days")
    end
end
