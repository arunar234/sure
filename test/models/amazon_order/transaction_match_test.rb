require "test_helper"

class AmazonOrder::TransactionMatchTest < ActiveSupport::TestCase
  setup do
    @account = accounts(:depository)
    @amazon = @account.family.amazon_accounts.create!(name: "Arun")
    @order = @amazon.orders.create!(order_number: "114-1", ordered_on: Date.new(2026, 12, 1), total: 60, items: [ { title: "Tape" } ])
  end

  test "finds the order through the exact payment, not the order total" do
    pay("114-1", 31.96)
    assert_equal @order, match("AMZN Mktp US", 31.96)
    assert_nil match("AMZN Mktp US", 60)
  end

  test "needs an Amazon merchant, a near date and a card payment" do
    pay("114-1", 31.96)
    assert_nil match("Target", 31.96)
    assert_nil match("AMZN Mktp US", 31.96, date: Date.new(2026, 12, 20))
    AmazonPaymentEvent.update_all(payment_method: "Amazon Store Card Points")
    assert_nil match("AMZN Mktp US", 31.96)
  end

  test "matches a Whole Foods receipt by total and day" do
    receipt = @amazon.orders.create!(order_number: "113-9", ordered_on: Date.new(2026, 12, 1), total: 41.18, whole_foods: true, items: [ { title: "Bananas" } ])
    pay("bfd7c6e4", 41.18, label: "Whole Foods KRK 10655")
    assert_equal receipt, match("WHOLEFDS KRK", 41.18)
  end

  private
    def pay(order_number, amount, label: "AMZN Mktp US")
      @amazon.payment_events.create!(source: "payments", kind: "charge", occurred_on: Date.new(2026, 12, 2), amount: amount, payment_method: "Visa", order_number: order_number, merchant_label: label, fingerprint: SecureRandom.hex)
    end

    def match(name, amount, date: Date.new(2026, 12, 3))
      entry = @account.entries.create!(name: name, date: date, amount: amount, currency: "USD", entryable: Transaction.new)
      AmazonOrder::TransactionMatch.for(entry.transaction)
    end
end
