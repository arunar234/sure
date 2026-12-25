require "test_helper"

class AmazonAccount::AutoSyncTest < ActiveSupport::TestCase
  PAYMENTS_URL = "https://www.amazon.com/cpe/yourpayments/transactions"
  ORDERS_URL = "https://www.amazon.com/your-orders/orders"

  setup do
    AmazonAccount::OrdersLibrary.stubs(:available?).returns(false)
    @account = families(:dylan_family).amazon_accounts.create!(name: "Arun")
    @account.save_session!(cookies: [ { name: "session-token", value: "old", domain: ".amazon.com", path: "/" } ], user_agent: "TestAgent")
  end

  test "fetches both pages with the saved cookies and keeps rotated ones" do
    payments = stub_request(:get, PAYMENTS_URL)
      .with(headers: { "Cookie" => "session-token=old", "User-Agent" => "TestAgent" })
      .to_return(status: 200, body: payments_html, headers: { "Set-Cookie" => "session-token=new; Domain=.amazon.com; Path=/" })
    orders = stub_request(:get, ORDERS_URL)
      .with(headers: { "Cookie" => "session-token=new" })
      .to_return(status: 200, body: "<html><body>No orders</body></html>")

    assert_equal 1, @account.auto_sync!

    assert_requested payments
    assert_requested orders
    @account.reload
    assert_equal "active", @account.auto_sync_status
    assert_equal "new", @account.session_cookie_list.sole["value"]
    assert_equal 1, @account.payment_events.count
    assert_not_nil @account.last_synced_at
  end

  test "drops pages that brought nothing new" do
    stub_request(:get, PAYMENTS_URL).to_return(status: 200, body: payments_html)
    stub_request(:get, ORDERS_URL).to_return(status: 200, body: "<html><body>No orders</body></html>")

    @account.auto_sync!
    assert_difference -> { @account.page_captures.count }, 0 do
      assert_equal 0, @account.auto_sync!
    end
    assert_equal 1, @account.page_captures.where(kind: "payments").count
  end

  test "a redirect to sign-in marks the login signed out and stops syncing it" do
    stub_request(:get, PAYMENTS_URL).to_return(status: 302, headers: { "Location" => "https://www.amazon.com/ap/signin?openid=x" })
    stub_request(:get, %r{https://www.amazon.com/ap/signin}).to_return(status: 200, body: '<input id="ap_email">')

    @account.auto_sync!

    @account.reload
    assert_equal "signed_out", @account.auto_sync_status
    assert_predicate @account.auto_sync_error, :present?
    assert_not_includes AmazonAccount.auto_syncable, @account
  end

  test "a captcha marks the login blocked" do
    stub_request(:get, PAYMENTS_URL).to_return(status: 200, body: '<form action="/errors/validateCaptcha">')

    @account.auto_sync!

    assert_equal "blocked", @account.reload.auto_sync_status
  end

  test "saving a fresh session after sign-out resumes syncing" do
    @account.update!(auto_sync_status: "signed_out")

    @account.save_session!(cookies: [ { name: "session-token", value: "fresh", domain: "www.amazon.com" } ], user_agent: nil)

    assert_includes AmazonAccount.auto_syncable, @account
  end

  test "with the amazon-orders library, imports what it read and keeps rotated cookies" do
    AmazonAccount::OrdersLibrary.stubs(:available?).returns(true)
    AmazonAccount::OrdersLibrary.any_instance.expects(:fetch)
      .with { |cookies:, days:, user_agent:| cookies.first["value"] == "old" && days == 90 && user_agent == "TestAgent" }
      .returns(library_result("ok", cookies: [ { "name" => "session-token", "value" => "rotated", "domain" => ".amazon.com", "path" => "/" } ]))

    assert_equal 3, @account.auto_sync!

    @account.reload
    assert_equal "active", @account.auto_sync_status
    assert_equal "rotated", @account.session_cookie_list.sole["value"]
    order = @account.orders.find_by!(order_number: "113-1111111-1111111")
    assert order.whole_foods
    assert_equal "Bananas", order.item_list.first[:title]
    assert_equal "Delivered Dec 3", order.item_list.first[:status]
    refund = @account.payment_events.find_by!(kind: "refund")
    assert_equal "6699", refund.card_last4
    assert_equal "Prime Store Card ****6699", refund.payment_method
  end

  test "with the library, a rejected session marks the login signed out" do
    AmazonAccount::OrdersLibrary.stubs(:available?).returns(true)
    AmazonAccount::OrdersLibrary.any_instance.stubs(:fetch).returns(library_result("signed_out"))

    @account.auto_sync!

    assert_equal "signed_out", @account.reload.auto_sync_status
    assert_equal "old", @account.session_cookie_list.sole["value"]
  end

  test "library and page reads of the same payment make one event" do
    AmazonAccount::OrdersLibrary.stubs(:available?).returns(true)
    AmazonAccount::OrdersLibrary.any_instance.stubs(:fetch).returns(library_result("ok"))
    @account.auto_sync!

    html = <<~HTML
      <a data-testid="transaction-link"><span>Dec 05, 2026</span><span>·</span><span>AMZN Mktp US</span>
        <span data-testid="method-details-name">Prime Store Card</span><span data-testid="method-details-number">6699</span>
        <span>Order #114-2222222-2222222</span><span>+$40.84</span><span>Refunded</span></a>
    HTML
    assert_no_difference -> { @account.payment_events.count } do
      AmazonAccount::PaymentsPageParser.new(@account, html).import!
    end
  end

  test "a payment read without its card digits is still the same payment" do
    row = { date: Date.new(2026, 12, 20), amount: 12.35.to_d, method: "Prime Store Card ****6699", merchant: "AMZN Mktp US", order_number: "114-1", refund: true }
    AmazonPaymentEvent.record!(@account, [ row ])

    assert_equal 0, AmazonPaymentEvent.record!(@account, [ row.merge(method: "Prime Store Card") ]).created
    event = @account.payment_events.sole
    assert_equal [ "Prime Store Card ****6699", "6699" ], [ event.payment_method, event.card_last4 ]
  end

  test "card digits that arrive later fill in the saved payment" do
    row = { date: Date.new(2026, 12, 20), amount: -12.35.to_d, method: "Prime Store Card", merchant: "AMZN Mktp US", order_number: "114-1" }
    AmazonPaymentEvent.record!(@account, [ row ])

    assert_equal 0, AmazonPaymentEvent.record!(@account, [ row.merge(method: "Prime Store Card ****6699") ]).created
    assert_equal "6699", @account.payment_events.sole.card_last4
  end

  test "equal payments on one day and on different cards stay apart" do
    row = { date: Date.new(2026, 12, 20), amount: -5.to_d, method: "Visa ****1111", merchant: "Amazon.com", order_number: "114-1" }
    rows = [ row, row, row.merge(method: "Visa ****2222") ]

    assert_equal 3, AmazonPaymentEvent.record!(@account, rows).created
    assert_equal 0, AmazonPaymentEvent.record!(@account, rows).created
    assert_equal 0, AmazonPaymentEvent.record!(@account, rows.map { |r| r.merge(method: "Visa") }).created
    assert_equal %w[1111 1111 2222], @account.payment_events.pluck(:card_last4).sort
  end

  private
    def library_result(status, cookies: nil)
      AmazonAccount::OrdersLibrary::Result.new(
        status: status,
        message: nil,
        orders: status == "ok" ? [
          {
            "order_number" => "113-1111111-1111111", "order_placed_date" => "2026-12-03", "grand_total" => 41.18,
            "is_whole_foods" => true, "cancelled" => false, "items" => [],
            "shipments" => [ { "delivery_status" => "Delivered Dec 3", "items" => [ { "title" => "Bananas", "image_link" => "https://img/b.jpg", "price" => 0.99 } ] } ]
          }
        ] : [],
        transactions: status == "ok" ? [
          { "completed_date" => "2026-12-04", "grand_total" => -41.18, "payment_method" => "Prime Store Card ••••6699",
            "payment_method_last_4" => "6699", "is_refund" => false, "order_number" => "113-1111111-1111111", "seller" => "Whole Foods KRK 10655" },
          { "completed_date" => "2026-12-05", "grand_total" => 40.84, "payment_method" => "Prime Store Card ••••6699",
            "payment_method_last_4" => "6699", "is_refund" => true, "order_number" => "114-2222222-2222222", "seller" => "AMZN Mktp US" }
        ] : [],
        cookies: cookies
      )
    end

    def payments_html
      <<~HTML
        <html><body><a data-testid="transaction-link"><div>
          <span>Dec 08, 2026</span><span>·</span><span>AMZN Mktp US</span>
          <span data-testid="method-details-name">Prime Store Card</span><span data-testid="method-details-number">6699</span>
          <span>Order #114-9447119-4942625</span><span>-$31.96</span><span>Charged</span>
        </div></a></body></html>
      HTML
    end
end
