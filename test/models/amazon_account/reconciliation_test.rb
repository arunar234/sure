require "test_helper"

class AmazonAccount::ReconciliationTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @family = families(:dylan_family)
    @amazon = @family.amazon_accounts.create!(name: "Arun")
    @card = accounts(:credit_card)
    plaid_account = plaid_accounts(:one)
    plaid_account.update!(mask: "1234")
    AccountProvider.create!(account: @card, provider: plaid_account)
    @today = Date.new(2026, 10, 15)
  end

  test "matches a refund to a same-amount credit on the card with that mask" do
    refund(amount: 41.43, on: Date.new(2026, 10, 1))
    credit = create_transaction(account: @card, amount: -41.43, date: Date.new(2026, 10, 4), name: "Payment received")

    row = reconcile.rows.sole
    assert_equal :confirmed, row.bucket
    assert_equal credit, row.credit
  end

  test "a credit is only used once" do
    refund(amount: 10, on: Date.new(2026, 9, 20), order: "114-0000000-0000001")
    refund(amount: 10, on: Date.new(2026, 9, 21), order: "114-0000000-0000002")
    create_transaction(account: @card, amount: -10, date: Date.new(2026, 9, 22), name: "AMAZON")

    assert_equal [ :confirmed, :missing ], reconcile.rows.sort_by { |r| r.event.occurred_on }.map(&:bucket)
  end

  test "old refunds with no credit are missing and count as money at risk; recent ones are pending" do
    refund(amount: 8.76, on: Date.new(2026, 9, 14), order: "114-0000000-0000003")
    refund(amount: 5.00, on: Date.new(2026, 10, 12), order: "114-0000000-0000004")

    rec = reconcile
    assert_equal 1, rec.counts[:missing]
    assert_equal 1, rec.counts[:pending]
    assert_equal 8.76.to_d, rec.money_at_risk
  end

  test "close but different amounts need review" do
    refund(amount: 50.00, on: Date.new(2026, 10, 1))
    create_transaction(account: @card, amount: -49.50, date: Date.new(2026, 10, 2), name: "AMAZON")

    assert_equal :review, reconcile.rows.sole.bucket
  end

  test "refunds to an unlinked card or gift card are not counted as missing" do
    refund(amount: 20, on: Date.new(2026, 9, 1), last4: "6699")
    @amazon.payment_events.create!(source: "gift_card", kind: "refund", occurred_on: Date.new(2026, 9, 1),
                                   amount: 7.5, payment_method: "Gift Card", fingerprint: "gc1")

    assert_equal %i[off_card unlinked], reconcile.rows.map(&:bucket).sort
    assert_equal 0, reconcile.money_at_risk
  end

  test "refunds to store card points are off-card, not missing" do
    @amazon.payment_events.create!(source: "payments", kind: "refund", occurred_on: Date.new(2026, 10, 19),
                                   amount: 6.09, payment_method: "Amazon Store Card Points", fingerprint: "pts1")

    assert_equal [ :off_card ], reconcile.rows.map(&:bucket)
    assert_equal 0, reconcile.money_at_risk
  end

  test "store card refunds can be left out" do
    refund(amount: 20, on: Date.new(2026, 9, 1), last4: "6699", method: "Prime Store Card ****6699")

    assert_empty AmazonAccount::Reconciliation.new(@family, include_store_card: false, today: @today).rows
  end

  test "returns not yet shipped back are at risk until shipped" do
    @amazon.orders.create!(order_number: "114-7777777-7777777", ordered_on: Date.new(2026, 9, 15), total: 55.19,
                           status: "Return started",
                           items: [ { title: "Speaker Stands", status: "Return started", status_detail: "Your refund will be processed when we receive your item." } ])
    @amazon.orders.create!(order_number: "114-8888888-8888888", ordered_on: Date.new(2026, 9, 11), total: 106,
                           status: "Refunded",
                           items: [ { title: "Sonos", status: "Refunded", status_detail: "Your return is in transit. Your refund has been issued." } ])

    rec = reconcile
    assert_equal 1, rec.counts[:not_shipped]
    assert_equal 55.19.to_d, rec.not_shipped_total
    assert_equal 1, rec.counts[:return_pending]
  end

  test "an order already refunded in Your Payments is not listed twice" do
    @amazon.orders.create!(order_number: "114-8888888-8888888", ordered_on: Date.new(2026, 9, 11), total: 106,
                           status: "Refunded", items: [ { title: "Sonos", status: "Refunded" } ])
    refund(amount: 106, on: Date.new(2026, 9, 28), order: "114-8888888-8888888")

    row = reconcile.rows.sole
    assert_equal "Sonos", row.item[:title]
  end

  private
    def reconcile
      AmazonAccount::Reconciliation.new(@family, today: @today)
    end

    def refund(amount:, on:, last4: "1234", order: "114-0000000-0000000", method: "Visa ****#{last4}")
      @amazon.payment_events.create!(source: "payments", kind: "refund", occurred_on: on, amount: amount,
                                     card_last4: last4, payment_method: method, order_number: order,
                                     fingerprint: SecureRandom.hex)
    end
end
