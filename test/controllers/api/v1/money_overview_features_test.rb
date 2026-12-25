# frozen_string_literal: true

require "test_helper"

# The endpoints behind the app's Investments, Cash forecast, Recap and Sort screens.
class Api::V1::MoneyOverviewFeaturesTest < ActionDispatch::IntegrationTest
  include EntriesTestHelper

  setup do
    @user = users(:family_admin)
    @family = @user.family
    @user.api_keys.active.destroy_all
    @write = { "X-Api-Key" => ApiKey.create!(user: @user, name: "W", scopes: [ "read_write" ], source: "mobile", display_key: "w_#{SecureRandom.hex(8)}").plain_key }
    @read = { "X-Api-Key" => ApiKey.create!(user: @user, name: "R", scopes: [ "read" ], source: "web", display_key: "r_#{SecureRandom.hex(8)}").plain_key }
  end

  test "all of them need signing in" do
    [ api_v1_portfolio_url, api_v1_cash_forecast_url, api_v1_recap_url("2026-01"), api_v1_categorization_url ].each do |url|
      get url
      assert_response :unauthorized
    end
  end

  test "portfolio adds a security up across accounts and names what isn't counted" do
    @family.accounts.where(accountable_type: %w[Investment Crypto]).destroy_all
    voo = Security.create!(ticker: "VOO", name: "Vanguard 500")
    [ [ "Brokerage", 2 ], [ "IRA", 3 ] ].each do |name, qty|
      account = @family.accounts.create!(name: name, balance: qty * 110, currency: "USD", owner: @user, accountable: Investment.new)
      account.holdings.create!(security: voo, date: Date.yesterday, qty: qty, price: 100, amount: qty * 100, currency: "USD", cost_basis: 88)
      account.holdings.create!(security: voo, date: Date.current, qty: qty, price: 110, amount: qty * 110, currency: "USD", cost_basis: 88)
    end
    @family.accounts.create!(name: "Unvested", balance: 9_000, currency: "USD", owner: @user, exclude_from_reports: true, accountable: Investment.new)

    get api_v1_portfolio_url, headers: @read
    assert_response :success
    body = response.parsed_body
    assert_equal 550, body["value"]
    position = body["positions"].sole
    assert_equal [ "VOO", 5.0, 110.0, 550.0, 100.0 ], position.values_at("ticker", "qty", "price", "value", "weight")
    assert_equal [ 110.0, 25.0 ], position["gain"].values_at("amount", "percent")
    assert_equal 50.0, position["day"]["amount"]
    assert_equal %w[IRA Brokerage], position["accounts"].map { |a| a["name"] }
    assert_equal [ "Unvested" ], body["not_counted"].map { |a| a["name"] }
  end

  test "cash forecast stays within its limits" do
    get api_v1_cash_forecast_url(days: 5000), headers: @read
    assert_response :success
    assert_equal 90, response.parsed_body["days"]
  end

  test "recap tells the month and refuses one that hasn't come" do
    @family.entries.where(entryable_type: "Transaction").destroy_all
    account = accounts(:depository)
    3.times { |i| create_transaction(account: account, name: "Cafe", amount: 5, date: Date.new(2026, 1, 3 + i)) }
    big = create_transaction(account: account, name: "Sofa", amount: 900, category: categories(:food_and_drink), date: Date.new(2026, 1, 20))
    create_transaction(account: account, name: "Pay", amount: -2000, date: Date.new(2026, 1, 15))
    create_transaction(account: account, name: "Moved", amount: 700, kind: "funds_movement", date: Date.new(2026, 1, 16))
    create_transaction(account: account, name: "Mortgage", amount: 1000, kind: "loan_payment", date: Date.new(2026, 1, 17))

    get api_v1_recap_url("2026-01"), headers: @read
    assert_response :success
    body = response.parsed_body
    assert_equal [ 2000.0, 1915.0, 85.0, 4, true ], body.values_at("income", "spent", "saved", "purchases", "finished")
    assert_equal big.entryable_id, body["biggest"].first["transaction_id"]
    assert_equal [ "Cafe", 3, 15.0 ], body["favorite"].values_at("name", "count", "total")
    assert_equal "2026-01-20", body["busiest_day"]["date"]
    assert_equal 27, body["quiet_days"]
    assert_equal({ "count" => 3, "total" => 15.0 }, body["unsorted"])

    [ 2.months.from_now.strftime("%Y-%m"), "nonsense" ].each do |month|
      get api_v1_recap_url(month), headers: @read
      assert_response :unprocessable_entity
    end
  end

  test "a group is sorted with a rule for the next ones, and put back" do
    @family.entries.where(entryable_type: "Transaction").destroy_all
    merchant = @family.merchants.create!(name: "Whole Foods Market", type: "FamilyMerchant")
    bought = Array.new(2) { |i| create_transaction(account: accounts(:depository), name: "WHOLEFDS MKT ##{i}", merchant: merchant, amount: 40 + i, date: Date.current - i) }
    category = categories(:food_and_drink)

    get api_v1_categorization_url, headers: @read
    group = response.parsed_body["groups"].sole
    assert_equal [ "Whole Foods Market", "expense", 2, 81.0 ], group.values_at("name", "type", "count", "total")
    assert_equal bought.map(&:entryable_id).sort, group["transaction_ids"].sort

    request = { transaction_ids: group["transaction_ids"], category_id: category.id, remember: true, name: group["name"], type: group["type"] }
    post api_v1_categorization_url, params: request, headers: @read, as: :json
    assert_response :forbidden

    post api_v1_categorization_url, params: request, headers: @write, as: :json
    assert_response :created
    assert_equal 2, response.parsed_body["updated"]
    rule = @family.rules.find(response.parsed_body["rule_id"])
    assert_equal [ category ], bought.map { |entry| entry.entryable.reload.category }.uniq
    later = create_transaction(account: accounts(:depository), name: "WFM 123", merchant: merchant, amount: 12)
    assert_equal [ later.entryable ], rule.matching_scope.where(category_id: nil).to_a

    delete api_v1_categorization_url, params: { transaction_ids: group["transaction_ids"], rule_id: rule.id }, headers: @write, as: :json
    assert_equal 2, response.parsed_body["updated"]
    assert_not Rule.exists?(rule.id)
    bought.each do |entry|
      assert_nil entry.reload.entryable.category_id
      assert_not entry.entryable.locked?(:category_id)
      assert_not entry.user_modified
    end
  end

  test "money that only moved stops counting, now and next time" do
    @family.entries.where(entryable_type: "Transaction").destroy_all
    moved = create_transaction(account: accounts(:depository), name: "Robinhood Funds Withdrawal", amount: 5000, date: Date.current.beginning_of_month)

    post api_v1_categorization_url, params: { transaction_ids: [ moved.entryable_id ], moved: true, remember: true, name: moved.name, type: "expense" }, headers: @write, as: :json
    assert_response :created
    rule_id = response.parsed_body["rule_id"]
    assert moved.entryable.reload.funds_movement?
    get api_v1_recap_url(Date.current.strftime("%Y-%m")), headers: @read
    assert_equal [ 0.0, 0 ], response.parsed_body.values_at("spent", "purchases")

    later = create_transaction(account: accounts(:depository), name: "Robinhood Funds Withdrawal", amount: 900)
    rule = @family.rules.find(rule_id)
    rule.apply
    assert later.reload.excluded

    delete api_v1_categorization_url, params: { transaction_ids: [ moved.entryable_id ], rule_id: rule.id }, headers: @write, as: :json
    assert moved.entryable.reload.standard?
  end

  test "sorting only reaches this family's transactions and categories" do
    other = families(:empty)
    account = other.accounts.create!(name: "Theirs", balance: 1, currency: "USD", accountable: Depository.new)
    theirs = create_transaction(account: account, name: "Theirs", amount: 9)

    post api_v1_categorization_url, params: { transaction_ids: [ theirs.entryable_id ], category_id: categories(:food_and_drink).id }, headers: @write, as: :json
    assert_equal 0, response.parsed_body["updated"]
    assert_nil theirs.entryable.reload.category_id

    post api_v1_categorization_url, params: { transaction_ids: [], category_id: other.categories.create!(name: "X", color: "#000000").id }, headers: @write, as: :json
    assert_response :unprocessable_entity
  end

  test "transactions can be filtered by size whichever way the money went" do
    @family.entries.where(entryable_type: "Transaction").destroy_all
    [ 20, 150, -300, 900 ].each { |amount| create_transaction(account: accounts(:depository), name: "T#{amount}", amount: amount) }

    get api_v1_transactions_url(amount_over: 100, amount_under: 500), headers: @read
    assert_equal %w[T-300 T150], response.parsed_body["transactions"].map { |t| t["name"] }.sort
  end
end
