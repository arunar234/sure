require "test_helper"

class CreditCard::StatementDetailsTest < ActiveSupport::TestCase
  setup do
    @plaid_account = plaid_accounts(:one)
    @plaid_account.update!(plaid_type: "credit", plaid_subtype: "credit card", raw_payload: { "balances" => { "limit" => 10000.0 } })
    @account = @plaid_account.current_account
    @account.update!(accountable: CreditCard.new)
    AccountProvider.find_or_create_by!(account: @account, provider: @plaid_account)
    @account.reload
  end

  test "reads the bill from Plaid" do
    share_bill

    card = CreditCard::StatementDetails.for(@account)

    assert card.bill_known?
    assert_equal 340.43.to_d, card.statement_balance
    assert_equal 25, card.minimum_payment
    assert_equal Date.new(2027, 1, 14), card.due_date
    assert_equal 30.24.to_d, card.apr
    assert_equal 10_000, card.credit_limit
    assert_not card.overdue?
    # The last payment was before this statement closed
    assert_equal 340.43.to_d, card.statement_remaining
  end

  test "a payment after the statement comes off what is left, never below zero" do
    share_bill("last_payment_date" => "2026-12-28", "last_payment_amount" => 300)
    assert_equal 40.43.to_d, CreditCard::StatementDetails.for(@account).statement_remaining

    share_bill("last_payment_date" => "2026-12-28", "last_payment_amount" => 500)
    assert_equal 0, CreditCard::StatementDetails.for(@account.reload).statement_remaining
  end

  test "without shared bill details only the limit is known" do
    card = CreditCard::StatementDetails.for(@account)

    assert_not card.bill_known?
    assert_nil card.due_date
    assert_equal 10_000, card.credit_limit
  end

  test "is only for credit cards" do
    assert_nil CreditCard::StatementDetails.for(accounts(:depository))
  end

  private
    def share_bill(overrides = {})
      @plaid_account.update!(raw_liabilities_payload: { "credit" => {
        "aprs" => [ { "apr_type" => "cash_apr", "apr_percentage" => 31.0 }, { "apr_type" => "purchase_apr", "apr_percentage" => 30.24 } ],
        "is_overdue" => false, "last_payment_amount" => 481.46, "last_payment_date" => "2026-12-18",
        "last_statement_issue_date" => "2026-12-22", "last_statement_balance" => 340.43,
        "minimum_payment_amount" => 25.0, "next_payment_due_date" => "2027-01-14"
      }.merge(overrides) })
      @account.reload
    end
end
