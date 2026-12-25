require "test_helper"

class StockVestTest < ActiveSupport::TestCase
  setup do
    @family = families(:dylan_family)
    @account = @family.accounts.create!(name: "TOD", balance: 0, currency: "USD", accountable: Investment.new)
    @amzn = Security.create!(ticker: "AMZN9", name: "Amazon.com Inc")
  end

  test "finds a vest with its price and the tax taken over the next days" do
    vest(Date.new(2026, 11, 16), 82, price: 260.01)
    tax(Date.new(2026, 11, 17), 4690.58)
    tax(Date.new(2026, 11, 17), 501.04)
    vest(Date.new(2026, 11, 23), 59, price: 256.5268)
    tax(Date.new(2026, 11, 24), 3329.72)

    assert_equal 2, StockVest::Detector.new(@family).run!
    assert_equal 0, StockVest::Detector.new(@family).run!

    first, second = @family.stock_vests.order(:vests_on).to_a
    assert_equal 5191.62.to_d, first.tax_withheld
    assert_in_delta 0.2435, first.withholding_rate, 0.0001
    assert_equal 3329.72.to_d, second.tax_withheld
  end

  test "continues each grant's rhythm until the shares run out" do
    [ [ 2026, 5, 18 ], [ 2026, 8, 17 ], [ 2026, 11, 16 ] ].each { |d| detected(Date.new(*d), 82) }
    [ [ 2026, 5, 21 ], [ 2026, 8, 21 ], [ 2026, 11, 23 ] ].each { |d| detected(Date.new(*d), 59) }

    rows = StockVest::Projection.new(@family, symbol: "AMZN9", unvested: 300, today: Date.new(2026, 12, 25)).rows

    assert_equal [ 82, 59, 82, 59, 18 ], rows.map { |_, shares| shares.to_i }
    assert_equal Date.new(2027, 2, 16), rows.first.first
    assert_equal 300, rows.sum(&:last)
    assert rows.none? { |date, _| date.on_weekend? }
  end

  test "projecting again replaces guesses but keeps what was typed" do
    [ [ 2026, 8, 17 ], [ 2026, 11, 16 ] ].each { |d| detected(Date.new(*d), 82) }
    typed = @family.stock_vests.create!(symbol: "AMZN9", vests_on: Date.new(2027, 1, 4), shares: 100)

    2.times { StockVest::Projection.new(@family, symbol: "AMZN9", unvested: 264, today: Date.new(2026, 12, 25)).save! }

    assert StockVest.exists?(typed.id)
    assert_equal 264, @family.stock_vests.upcoming(Date.new(2026, 12, 25)).sum(:shares)
  end

  private
    def vest(date, shares, price:)
      @amzn.prices.create!(date: date, price: price, currency: "USD")
      @account.entries.create!(name: "AMAZON.COM INC - YOU BOUGHT RSU#### AMAZON.COM INC (AMZN)", date: date, amount: 0, currency: "USD",
                               entryable: Trade.new(security: @amzn, qty: shares, price: 0, currency: "USD"))
    end

    def tax(date, amount)
      @account.entries.create!(name: "JOURNALED RSU US Federal", date: date, amount: amount, currency: "USD", entryable: Transaction.new)
    end

    def detected(date, shares)
      @family.stock_vests.create!(symbol: "AMZN9", vests_on: date, shares: shares, source: "detected")
    end
end
