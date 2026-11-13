require "test_helper"

class AmazonAccount::OrdersPageParserTest < ActiveSupport::TestCase
  setup do
    @account = families(:dylan_family).amazon_accounts.create!(name: "Arun")
  end

  test "reads order header, items and per-shipment return status" do
    html = <<~HTML
      <body>
        <div class="order-card js-order-card">
          <div><span>Order placed</span><span>September 15, 2026</span></div>
          <div><span>Total</span><span>$141.63</span></div>
          <div><span>Order # 114-5555555-5555555</span></div>
          <div class="delivery-box">
            <span>Return started</span>
            <span>Your refund will be processed when we receive your item.</span>
            <a href="/dp/B0SONOS"><img src="https://m.media-amazon.com/sonos.jpg" alt="Sonos Era 100 - Black"></a>
            <a href="/dp/B0SONOS">Sonos Era 100 - Black</a>
            <a href="/dp/B0SONOS">Buy it again</a>
          </div>
        </div>
        <div class="order-card js-order-card">
          <div><span>Order placed</span><span>September 14, 2026</span></div>
          <div><span>Total</span><span>$9.92</span></div>
          <div><span>Order # 114-6666666-6666666</span></div>
          <div class="delivery-box"><span>Delivered September 16</span><a href="/gp/product/B0BIDET">Portable Bidet</a></div>
        </div>
      </body>
    HTML

    result = AmazonAccount::OrdersPageParser.new(@account, html).import!
    assert_equal 2, result.found

    order = @account.orders.find_by!(order_number: "114-5555555-5555555")
    assert_equal Date.new(2026, 9, 15), order.ordered_on
    assert_equal 141.63.to_d, order.total
    assert_equal "Return started", order.status
    assert order.returns?

    item = order.item_list.sole
    assert_equal "Sonos Era 100 - Black", item[:title]
    assert_equal "https://m.media-amazon.com/sonos.jpg", item[:image_url]
    assert_match "when we receive your item", item[:status_detail]

    assert_not @account.orders.find_by!(order_number: "114-6666666-6666666").returns?
  end
end
