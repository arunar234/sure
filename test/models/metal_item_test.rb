require "test_helper"

class MetalItemTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  setup do
    @family = families(:dylan_family)
    Security.any_instance.stubs(:import_provider_prices).returns(0)
  end

  test "pure metal weight follows unit and purity" do
    ring = MetalItem.new(weight: 10, unit: "g", purity: 0.916)
    assert_in_delta 0.2945, ring.pure_troy_ounces, 0.0001

    coin = MetalItem.new(weight: 1, unit: "ozt", purity: 0.9999)
    assert_in_delta 0.9999, coin.pure_troy_ounces, 0.00001

    biscuit = MetalItem.new(weight: 1, unit: "tola", purity: 1)
    assert_in_delta 0.375, biscuit.pure_troy_ounces, 0.0001
  end

  test "one account per metal, as an other asset" do
    gold = MetalItem.account_for(@family, "gold")
    @family.metal_items.create!(account: gold, metal: "gold", description: "Coin", weight: 1, unit: "ozt", bought_on: Date.current)

    assert_equal gold, MetalItem.account_for(@family, "gold")
    assert_equal "OtherAsset", gold.accountable_type
    assert_equal "Gold (physical)", gold.name
    assert_not_equal gold, MetalItem.account_for(@family, "silver")
  end

  test "rejects future purchases and another family's account" do
    other = families(:empty).accounts.create!(name: "X", balance: 0, currency: "USD", accountable: OtherAsset.new)
    item = @family.metal_items.new(account: other, metal: "gold", description: "Bar", weight: 1, unit: "g", bought_on: Date.current + 1)

    assert_not item.valid?
    assert item.errors[:bought_on].any?
    assert item.errors[:account].any?
  end

  test "valuer writes a value for each week since purchase and for today" do
    account = MetalItem.account_for(@family, "gold")
    security = MetalItem.security_for("gold")
    security.prices.create!(date: 20.days.ago.to_date, price: 3000, currency: "USD")
    security.prices.create!(date: Date.current, price: 3500, currency: "USD")
    @family.metal_items.create!(account: account, metal: "gold", description: "Coin", weight: 1, unit: "ozt", bought_on: 20.days.ago.to_date)
    @family.metal_items.create!(account: account, metal: "gold", description: "Ring", weight: 31.1034768, unit: "g", purity: 0.5, bought_on: 5.days.ago.to_date)

    perform_enqueued_jobs { MetalItem::Valuer.new(account, "gold").rebuild! }

    assert_equal 3500 * 1.5, account.reload.balance
    values = account.entries.where(entryable_type: "Valuation").joins("JOIN valuations ON valuations.id = entries.entryable_id")
                    .where(valuations: { kind: "reconciliation" }).order(:date).pluck(:date, :amount).to_h
    assert_equal 3000, values[20.days.ago.to_date]
    assert_equal 3000 * 1.5, values[5.days.ago.to_date]
    assert_equal 3500 * 1.5, values[Date.current]
    assert_equal 0, account.entries.joins("JOIN valuations ON valuations.id = entries.entryable_id")
                           .where(valuations: { kind: "opening_anchor" }).sole.amount
  end

  test "refreshing today only writes when the value moved" do
    account = MetalItem.account_for(@family, "silver")
    security = MetalItem.security_for("silver")
    price = security.prices.create!(date: Date.current, price: 40, currency: "USD")
    @family.metal_items.create!(account: account, metal: "silver", description: "Bar", weight: 10, unit: "ozt", bought_on: Date.current)
    valuer = MetalItem::Valuer.new(account, "silver")
    valuer.rebuild!

    price.update!(price: 42)
    valuer.refresh_today!

    today = account.entries.where(date: Date.current, entryable_type: "Valuation").order(:created_at).last
    assert_equal 420, today.amount
  end
end
