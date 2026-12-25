require "test_helper"

class TaxYearTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    @family = @user.family
    @account = @family.accounts.create!(name: "Brokerage", balance: 0, currency: "USD", owner: @user, accountable: Investment.new(subtype: "brokerage"))
    @security = Security.create!(ticker: "TAXY", name: "Taxy")
  end

  test "a sale with no reported cost is listed as unknown, not as all gain" do
    sell(10, 100, avg_cost: 0)
    sell(5, 100, avg_cost: 60, date: Date.new(2026, 7, 1))

    unknown, known = year.sales
    assert_nil unknown.gain
    assert_equal 200, known.gain
    assert_equal 200, year.known_gain
    assert_equal 1, year.sales_without_cost.size
  end

  test "shares sold the day they vest cost that day's price" do
    @family.stock_vests.create!(symbol: "TAXY", vests_on: Date.new(2026, 3, 2), shares: 10, price: 99, source: "detected")
    sell(10, 100, avg_cost: 0)

    assert_equal "vest", year.sales.sole.cost_source
    assert_equal 10, year.known_gain
  end

  test "counts dividends and withholding apart, and leaves out sheltered accounts" do
    income("Cash dividend of $25.99 from VOO", -25.99)
    income("VOO - TAX WITHHELD on dividend", 6)
    income("Dividend reinvestment purchase", -9)
    ira = @family.accounts.create!(name: "BROKERAGELINK", balance: 0, currency: "USD", owner: @user, accountable: Investment.new(subtype: "brokerage"))
    income("Cash dividend", -500, account: ira)

    assert_equal 25.99.to_d, year.dividends.sum(&:amount)
    assert_equal 6, year.withheld.sum(&:amount)
    assert_not_includes year.included_accounts, ira
    assert_equal 500, year(account_ids: [ ira.id ]).dividends.sum(&:amount)
  end

  test "exports spreadsheets without running a bank's text as a formula" do
    income("=HYPERLINK(1) dividend", -5)
    files = TaxYear::Export.new(year).files

    assert_includes files["dividends.csv"], "'=HYPERLINK(1) dividend"
    assert_includes files.keys, "sales.csv"
    names = Zip::InputStream.open(StringIO.new(TaxYear::Export.new(year).to_zip)) { |zip| [].tap { |n| while (e = zip.get_next_entry) do n << e.name end } }
    assert_equal files.keys, names
  end

  private
    def year(**options)
      TaxYear.new(@family, user: @user, year: 2026, **options)
    end

    def sell(qty, price, avg_cost:, date: Date.new(2026, 3, 2))
      @account.holdings.create!(security: @security, date: date, qty: qty, price: price, amount: qty * price, currency: "USD", cost_basis: avg_cost)
      @account.entries.create!(name: "Sold", date: date, amount: -qty * price, currency: "USD", entryable: Trade.new(security: @security, qty: -qty, price: price, currency: "USD"))
    end

    def income(name, amount, account: @account)
      account.entries.create!(name: name, date: Date.new(2026, 5, 1), amount: amount, currency: "USD", entryable: Transaction.new)
    end
end
