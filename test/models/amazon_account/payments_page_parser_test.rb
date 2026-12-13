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

  test "reads the current page's transaction blocks" do
    row = lambda do |date, merchant, name, last4, order, amount, status|
      number = last4 ? %(<span data-testid="method-details-prefix">••••</span><span data-testid="method-details-number">#{last4}</span>) : ""
      <<~ROW
        <a data-testid="transaction-link"><div>
          <span>#{date}</span><span>·</span><span>#{merchant}</span>
          <div data-testid="method-details-text-wrapper"><span data-testid="method-details-name">#{name}</span>#{number}</div>
          <span>Order ##{order}</span><span>#{amount}</span><span>#{status}</span>
        </div></a>
      ROW
    end
    html = "<html><body>" +
      row.call("Dec 08, 2026", "AMZN Mktp US", "Prime Store Card", "6699", "114-9447119-4942625", "-$31.96", "Charged") +
      row.call("Dec 03, 2026", "Whole Foods KRK 10655", "Prime Store Card", "6699", "bfd7c6e4-9f27-4e19-a481-5188e28cdad9", "-$41.18", "Charged") +
      row.call("Nov 10, 2026", "AMZN Mktp US", "Prime Store Card", "6699", "114-6945840-0320252", "+$40.84", "Refunded") +
      row.call("Dec 10, 2026", "AMZN Mktp US", "Amazon Store Card Points", nil, "114-0254243-3845802", "-$2.26", "Charged") +
      "</body></html>"

    result = AmazonAccount::PaymentsPageParser.new(@account, html).import!

    assert_equal 4, result.found
    refund = @account.payment_events.find_by!(kind: "refund")
    assert_equal 40.84.to_d, refund.amount
    assert_equal "6699", refund.card_last4
    assert_equal Date.new(2026, 11, 10), refund.occurred_on
    assert_equal "Prime Store Card ****6699", refund.payment_method

    whole_foods = @account.payment_events.find_by!(merchant_label: "Whole Foods KRK 10655")
    assert_equal "bfd7c6e4-9f27-4e19-a481-5188e28cdad9", whole_foods.order_number
    assert_equal "charge", whole_foods.kind

    points = @account.payment_events.find_by!(order_number: "114-0254243-3845802")
    assert_nil points.card_last4
    assert_equal "Amazon Store Card Points", points.payment_method
  end

  test "reads the rows embedded in the page data when nothing is rendered" do
    data = {
      props: { pageProps: { state: { transactionResponseState: { visibleTransactionResponse: { transactionList: [
        {
          formattedAmount: "+$13.24", formattedDate: "Dec 08, 2026", statementDescriptor: "AMZN Mktp US",
          orderData: [ { orderDisplayString: "Order #114-9447119-4942625" } ],
          statusInfo: { status: "Approved", label: "Refunded" },
          paymentMethodDisplayStringData: { paymentMethodName: "Prime Store Card", paymentMethodNumber: { prefix: "••••", lastDigits: "6699" } }
        }
      ] } } } } }
    }
    html = %(<html><body><div id="__next"></div><script id="__NEXT_DATA__" type="application/json">#{data.to_json}</script></body></html>)

    result = AmazonAccount::PaymentsPageParser.new(@account, html).import!

    assert_equal 1, result.found
    event = @account.payment_events.sole
    assert_equal "refund", event.kind
    assert_equal 13.24.to_d, event.amount
    assert_equal "6699", event.card_last4
    assert_equal "114-9447119-4942625", event.order_number
  end
end
