require "test_helper"

class AmazonAccount::PaymentsPageParserTest < ActiveSupport::TestCase
  setup do
    @account = families(:dylan_family).amazon_accounts.create!(name: "Arun")
  end

  test "reads charges, refunds and pending rows with card and order" do
    html = <<~HTML
      <html><body><div class="transactions">
        <div>In Progress</div>
        <div>October 2, 2026</div>
        <div><span>Visa ****1234</span><span>-$41.43</span></div>
        <div><a href="#">Order #114-1111111-1111111</a></div><div>AMZN Mktp US</div>
        <div>Completed</div>
        <div>September 30, 2026</div>
        <div><span>Prime Store Card ****6699</span><span>+$106.00</span></div>
        <div><a href="#">Refund: Order #114-2222222-2222222</a></div><div>Amazon.com</div>
        <div><span>Prime Store Card ****6699</span><span>-$3.86</span></div>
        <div><a href="#">Order #114-3333333-3333333</a></div><div>Amazon.com</div>
        <script>var x = "Visa ****9999 -$1.00";</script>
      </div></body></html>
    HTML

    result = AmazonAccount::PaymentsPageParser.new(@account, html).import!

    assert_equal 3, result.found
    assert_equal 3, result.created

    refund = @account.payment_events.find_by!(kind: "refund")
    assert_equal 106.to_d, refund.amount
    assert_equal "6699", refund.card_last4
    assert_equal "114-2222222-2222222", refund.order_number
    assert_equal Date.new(2026, 9, 30), refund.occurred_on
    assert_not refund.pending?

    pending = @account.payment_events.find_by!(order_number: "114-1111111-1111111")
    assert pending.pending?
    assert_equal "charge", pending.kind
    assert_equal "1234", pending.card_last4
    assert_equal "AMZN Mktp US", pending.merchant_label
  end

  test "re-importing the same page creates nothing new" do
    html = "<body><div>September 30, 2026</div><div>Visa ****1234</div><div>+$5.00</div><div>Refund: Order #114-2222222-2222222</div></body>"
    AmazonAccount::PaymentsPageParser.new(@account, html).import!
    result = AmazonAccount::PaymentsPageParser.new(@account, html).import!

    assert_equal 1, result.found
    assert_equal 0, result.created
  end
end
