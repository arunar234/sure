require "test_helper"

class CashForecastTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @user = users(:empty)
    @family = @user.family
    @today = Date.new(2026, 12, 24)
    @checking = @family.accounts.create!(name: "Checking", balance: 5_000, currency: "USD", owner: @user, accountable: Depository.new)
  end

  test "a monthly paycheck and phone bill are carried forward" do
    { "Amazon - Amazon.com Svcs-Payroll 0926" => [ "2026-09-28", -7000 ], "Amazon - Amazon.com Svcs - Payr 1026" => [ "2026-10-29", -4474 ], "Amazon - Amazon.com Svcs - Payr 1126" => [ "2026-11-25", -4480 ] }.each { |name, (date, amount)| pay(name, date, amount) }
    %w[2026-09-19 2026-10-19 2026-11-19 2026-12-21].zip([ 410, 405, 495, 417 ]).each { |date, amount| pay("T-Mobile - PCS", date, amount) }

    events = forecast.events
    assert_equal [ [ Date.new(2026, 12, 25), 4480 ], [ Date.new(2027, 1, 25), 4480 ] ], events.select { |e| e.amount.positive? }.map { |e| [ e.date, e.amount ] }
    assert_equal [ [ Date.new(2027, 1, 21), -417 ] ], events.select { |e| e.amount.negative? }.map { |e| [ e.date, e.amount ] }
    assert_equal 3, events.first.seen
    assert_equal 5_000, forecast.as_json[:balance]
  end

  test "irregular, stopped, wildly varying and transferred money is left out" do
    %w[2026-10-05 2026-10-12 2026-11-20].each { |date| pay("Venmo cashout", date, -900) }
    %w[2026-06-01 2026-07-01 2026-08-01].each { |date| pay("Old gym", date, 40) }
    %w[2026-10-03 2026-11-03 2026-12-03].zip([ 4602, 117, 1229 ]).each { |date, amount| pay("Capital One Mobile", date, amount) }
    %w[2026-10-15 2026-11-15 2026-12-15].each { |date| pay("To savings", date, 500, kind: "funds_movement") }

    assert_empty forecast.events
  end

  test "a card's bill is owed on its due date and other cards are named" do
    card = @family.accounts.create!(name: "Visa", balance: 340, currency: "USD", owner: @user, accountable: CreditCard.new)
    @family.accounts.create!(name: "Store card", balance: 90, currency: "USD", owner: @user, accountable: CreditCard.new)
    CreditCard::StatementDetails.stubs(:for).with { |account| account.name == "Store card" }.returns(nil)
    CreditCard::StatementDetails.stubs(:for).with { |account| account == card }.returns(stub(statement_remaining: 340, minimum_payment: 25, due_date: @today + 9))

    event = forecast.events.sole
    assert_equal [ "card:#{card.id}", @today + 9, -340 ], [ event.key, event.date, event.amount ]
    assert_equal [ "Store card" ], forecast.as_json[:cards_without_bill]
  end

  test "a tracked bill is used instead of the pattern behind it" do
    %w[2026-09-19 2026-10-19 2026-11-19].each { |date| pay("T-Mobile PCS", date, 400) }
    @family.recurring_transactions.create!(account: @checking, name: "T-Mobile PCS", amount: 400, currency: "USD", expected_day_of_month: 28, last_occurrence_date: Date.new(2026, 11, 28), next_expected_date: Date.new(2026, 12, 28), status: "active")

    assert_equal [ "bill" ], forecast.events.map(&:kind).uniq
  end

  private
    def forecast
      CashForecast.new(@family, user: @user, today: @today)
    end

    def pay(name, date, amount, kind: "standard")
      create_transaction(account: @checking, name: name, date: Date.parse(date), amount: amount, kind: kind)
    end
end
