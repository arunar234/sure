# Parses an Order History page (amazon.com/your-orders/orders). Each order card
# has a header (order date, total, "Order # …") and one or more shipment boxes,
# each with a status line ("Return started", "Refunded", "Delivered …"), an
# optional detail line, and product links with thumbnails.
class AmazonAccount::OrdersPageParser < AmazonAccount::PageParser
  CARD_SELECTORS = ".order-card, .js-order-card, .a-box-group.order"
  SHIPMENT_SELECTORS = ".shipment, .delivery-box, .a-box.shipment"
  STATUS = /\A(return started|return complete|return received|return in transit|refunded|refund issued|replacement.*|delivered.*|arriving.*|now arriving.*|shipped|cancelled|canceled|order cancelled|not yet shipped|preparing for shipment)\b/i
  PRODUCT_LINK = %r{/dp/|/gp/product/}

  def orders
    doc.css(CARD_SELECTORS).filter_map { |card| parse_card(card) }.uniq { |o| o[:order_number] }
  end

  def import!
    created = 0
    found = orders.each do |attrs|
      order = amazon_account.orders.find_or_initialize_by(order_number: attrs[:order_number])
      created += 1 if order.new_record?
      order.update!(attrs.except(:order_number))
    end.size
    Result.new(found: found, created: created)
  end

  private
    def parse_card(card)
      lines = lines_of(card)
      number = lines.join(" ")[ORDER_NUMBER, 1] or return nil
      text = lines.join(" ")

      shipments = card.css(SHIPMENT_SELECTORS)
      shipments = [ card ] if shipments.empty?
      items = shipments.flat_map { |box| items_in(box, status_in(box)) }.uniq { |i| i[:title] }
      order_status = items.map { |i| i[:status] }.compact.find { |s| AmazonOrder.return_status?(s) } || items.first&.dig(:status)

      {
        order_number: number,
        ordered_on: value_after(lines, /\Aorder placed\z/i) { |v| parse_date(v) },
        total: value_after(lines, /\Atotal\z/i) { |v| parse_money(v)&.abs },
        status: order_status,
        whole_foods: text.match?(/whole foods/i),
        cancelled: text.match?(/\b(order )?cancel(l)?ed\b/i) && items.all? { |i| i[:status].to_s.match?(/cancel/i) || i[:status].nil? },
        items: items
      }
    end

    def value_after(lines, label)
      idx = lines.index { |l| l.match?(label) } or return nil
      lines[(idx + 1)..(idx + 2)].each do |candidate|
        value = yield(candidate)
        return value if value
      end
      nil
    end

    def status_in(box)
      lines = lines_of(box)
      idx = lines.index { |l| l.match?(STATUS) } or return [ nil, nil ]
      detail = lines[idx + 1]
      detail = nil if detail.nil? || detail.match?(STATUS) || detail.length < 15
      [ lines[idx], detail ]
    end

    def items_in(box, (status, detail))
      box.css("a[href]").filter_map do |a|
        next unless a["href"].match?(PRODUCT_LINK)

        title = a.text.gsub(/[[:space:]]+/, " ").strip
        img = a.at("img")
        title = img["alt"].to_s.strip if title.blank? && img
        next if title.blank? || title.match?(/\A(buy it again|view your item|write a product review)\z/i)

        image = img&.[]("src") || box.css("img").find { |i| i["alt"].to_s.strip == title }&.[]("src")
        { title: title, image_url: image, status: status, status_detail: detail }.compact
      end
    end
end
