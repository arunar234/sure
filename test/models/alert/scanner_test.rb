require "test_helper"

class Alert::ScannerTest < ActiveSupport::TestCase
  setup do
    @family = families(:dylan_family)
    @today = @family.local_date
    @account = accounts(:depository)
    @family.accounts.where.not(id: @account.id).update_all(status: "disabled")
    @family.recurring_transactions.destroy_all
  end

  test "raises a large charge once, even when it posts again under a new id" do
    pending = charge(250)
    assert_equal [ "large_charge" ], scan.map(&:kind)
    assert_empty scan

    pending.destroy!
    charge(250)
    assert_empty scan
  end

  test "leaves out small charges, transfers, excluded and old ones" do
    charge(199)
    charge(900, excluded: true)
    charge(900, date: @today - 30.days)
    out = charge(900)
    into = accounts(:connected).tap { |a| a.update!(family: @family) }.entries.create!(name: "In", date: @today, amount: -900, currency: "USD", entryable: Transaction.new)
    Transfer.create!(outflow_transaction: out.transaction, inflow_transaction: into.transaction, status: "pending")

    assert_empty scan
  end

  test "uses the lowest amount anyone in the family asked for" do
    Alert::Settings.for(users(:family_admin)).update!(large_charge_over: 50)
    charge(60)
    assert_equal 1, scan.size
  end

  test "reminds about a card three days out, then the day before, then when overdue" do
    account = card(due: @today + 3)
    assert_match "in 3 days", scan.sole.title
    assert_empty scan

    travel_to(@today + 2.days) { @today = @family.local_date; assert_match "tomorrow", scan.sole.title }
    travel_to(@today + 2.days) { @today = @family.local_date; assert_match "overdue", scan.sole.title }
    assert_equal account.id, @family.alerts.recent.first.data["account_id"]
  end

  test "says nothing about a statement that is paid" do
    card(due: @today + 1, last_payment_date: @today.iso8601, last_payment_amount: 340.43)
    assert_empty scan
  end

  test "low balance only when it falls through the line" do
    @account.update!(balance: 100)
    @account.balances.delete_all
    @account.balances.create!(date: @today - 1, balance: 90, currency: @account.currency)
    assert_empty scan

    @account.balances.where(date: @today - 1).delete_all
    @account.balances.create!(date: @today - 1, balance: 900, currency: @account.currency)
    assert_equal "low_balance", scan.sole.kind
  end

  test "a connection that needs signing in is raised once a week" do
    @family.plaid_items.update_all(status: "requires_update")
    assert_equal [ "connection_broken" ], scan.map(&:kind).uniq
    assert_empty scan
  end

  private
    def scan
      Alert::Scanner.new(@family.reload).run!
    end

    def charge(amount, date: @today, excluded: false)
      @account.entries.create!(name: "Costco", date: date, amount: amount, currency: "USD", excluded: excluded, entryable: Transaction.new)
    end

    def card(due:, **credit)
      plaid_account = plaid_accounts(:one)
      plaid_account.current_account.update!(accountable: CreditCard.new, family: @family, status: "active")
      AccountProvider.find_or_create_by!(account: plaid_account.current_account, provider: plaid_account)
      plaid_account.update!(raw_liabilities_payload: { "credit" => { "last_statement_balance" => 340.43, "last_statement_issue_date" => (@today - 10).iso8601, "next_payment_due_date" => due.iso8601 }.merge(credit.stringify_keys) })
      plaid_account.current_account
    end
end
