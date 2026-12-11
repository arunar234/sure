require "test_helper"

class PlaidAccount::Investments::FreshestPricesTest < ActiveSupport::TestCase
  setup do
    @plaid_account = plaid_accounts(:one)
    @plaid_account.update!(plaid_type: "investment", current_balance: 3000)
    @today = Date.new(2026, 12, 11)
    # A security with no fixture prices, so only the prices a test adds exist.
    @security = Security.create!(ticker: "FRESHTEST", name: "Fresh Test", exchange_operating_mic: "XNAS")
    @resolver = PlaidAccount::Investments::SecurityResolver.new(@plaid_account)
    @resolver.stubs(:resolve).returns(PlaidAccount::Investments::SecurityResolver::Response.new(security: @security, cash_equivalent?: false, brokerage_cash?: false))
  end

  test "uses Plaid's newer close price over a stale institution price" do
    payload(institution_as_of: "2026-12-09", close_price: 190, close_as_of: "2026-12-10")

    price = prices.for(holding)
    assert_equal 190, price.amount
    assert_equal Date.new(2026, 12, 10), price.date
    assert_equal "plaid_close", price.source
    assert_equal(-100, prices.value_change(holding)) # 10 shares x (190 - 200)
  end

  test "keeps Plaid's institution price when nothing is newer" do
    payload(institution_as_of: "2026-12-10", close_price: 190, close_as_of: "2026-12-10")

    assert_equal "plaid", prices.for(holding).source
    assert_equal 0, prices.value_change(holding)
  end

  test "uses a newer market data price" do
    payload(institution_as_of: "2026-12-09", close_price: 190, close_as_of: "2026-12-10")
    @security.prices.create!(date: @today, price: 185, currency: "USD")

    price = prices.for(holding)
    assert_equal 185, price.amount
    assert_equal "market", price.source
  end

  test "a security Plaid can't price follows its proxy's close price" do
    @plaid_account.update!(raw_holdings_payload: {
      holdings: [ { security_id: "rsu", quantity: 901, institution_price: 259.43, institution_price_as_of: "2026-12-09", iso_currency_code: "USD" } ],
      securities: [
        { security_id: "rsu", ticker_symbol: "AMAZON.RSU", type: "equity", close_price: nil, proxy_security_id: "amzn" },
        { security_id: "amzn", ticker_symbol: "AMZN", type: "equity", close_price: 249.89, close_price_as_of: "2026-12-10", iso_currency_code: "USD" }
      ]
    })
    rsu = @plaid_account.raw_holdings_payload["holdings"].first

    price = prices.for(rsu)
    assert_equal 249.89, price.amount
    assert_equal Date.new(2026, 12, 10), price.date
  end

  test "ignores prices dated after today" do
    payload(institution_as_of: "2026-12-09", close_price: 190, close_as_of: "2026-12-12")

    assert_equal "plaid", prices.for(holding).source
  end

  test "the balance follows the newest prices and the cash split stays the same" do
    payload(institution_as_of: "2026-12-09", close_price: 190, close_as_of: "2026-12-10")
    calculator = PlaidAccount::Investments::BalanceCalculator.new(@plaid_account, security_resolver: resolver, freshest_prices: prices)

    assert_equal 2900, calculator.balance       # 3000 reported - 100 repricing
    assert_equal 1000, calculator.cash_balance  # 3000 reported - 2000 of AAPL at Plaid's price
  end

  private
    def payload(institution_as_of:, close_price:, close_as_of:)
      @plaid_account.update!(raw_holdings_payload: {
        holdings: [ { security_id: "plaid_aapl", quantity: 10, institution_price: 200, institution_price_as_of: institution_as_of, iso_currency_code: "USD" } ],
        securities: [ { security_id: "plaid_aapl", ticker_symbol: "AAPL", type: "equity", market_identifier_code: "XNAS",
                        close_price: close_price, close_price_as_of: close_as_of, iso_currency_code: "USD" } ]
      })
    end

    def holding = @plaid_account.raw_holdings_payload["holdings"].first
    def resolver = @resolver
    def prices = @prices ||= PlaidAccount::Investments::FreshestPrices.new(@plaid_account, security_resolver: resolver, today: @today)
end
