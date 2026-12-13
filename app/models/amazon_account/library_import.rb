# Saves what the amazon-orders library read (Order#to_dict and
# Transaction#to_dict) into the same records the page parsers write.
class AmazonAccount::LibraryImport
  attr_reader :account

  def initialize(account)
    @account = account
  end

  # Returns how many orders and payments were new.
  def import!(orders:, transactions:)
    import_orders(orders) + import_transactions(transactions)
  end

  private
    def import_orders(orders)
      created = 0
      orders.each do |data|
        number = data["order_number"].presence or next
        order = account.orders.find_or_initialize_by(order_number: number)
        created += 1 if order.new_record?

        items = items_from(data, order)
        status = items.map { |i| i[:status] }.compact.find { |s| AmazonOrder.return_status?(s) } || items.first&.dig(:status)
        order.update!(
          ordered_on: parse_date(data["order_placed_date"]) || order.ordered_on,
          total: data["grand_total"].nil? ? order.total : data["grand_total"].to_d.abs,
          status: status || order.status,
          whole_foods: data["is_whole_foods"] == true || order.whole_foods,
          cancelled: data["cancelled"] == true,
          items: items.presence || order.items
        )
      end
      created
    end

    # Items with their shipment's status; status details the order page
    # reader found earlier are kept, since the library doesn't read them.
    def items_from(data, order)
      earlier = order.item_list.index_by { |i| i[:title] }
      shipped = Array(data["shipments"]).flat_map do |shipment|
        Array(shipment["items"]).map { |item| [ item, shipment["delivery_status"] ] }
      end
      shipped_titles = shipped.map { |item, _| item["title"] }
      loose = Array(data["items"]).reject { |item| shipped_titles.include?(item["title"]) }.map { |item| [ item, nil ] }

      (shipped + loose).filter_map do |item, status|
        title = item["title"].to_s.squish.presence or next
        {
          title: title,
          image_url: item["image_link"],
          price: item["price"],
          status: status.presence || earlier.dig(title, :status),
          status_detail: earlier.dig(title, :status_detail)
        }.compact
      end.uniq { |i| i[:title] }
    end

    def import_transactions(transactions)
      rows = transactions.filter_map do |t|
        date = parse_date(t["completed_date"]) or next
        next if t["grand_total"].nil?

        name = t["payment_method"].to_s.sub(/[\s•*]+\d{4}\s*\z/, "").squish.presence || "Unknown"
        last4 = t["payment_method_last_4"].presence
        {
          date: date,
          amount: t["grand_total"].to_d,
          method: last4 ? "#{name} ****#{last4}" : name,
          merchant: t["seller"].presence,
          order_number: t["order_number"].presence,
          refund: t["is_refund"] == true,
          pending: false
        }
      end
      AmazonPaymentEvent.record!(account, rows).created
    end

    def parse_date(value)
      Date.iso8601(value.to_s)
    rescue Date::Error
      nil
    end
end
