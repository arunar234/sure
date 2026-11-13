# Parses the "Gift Card Activity" table on amazon.com/gp/css/gc/balance:
# Date | Description | Amount | Closing balance. Refunds credited to the gift
# card balance are the "Off-Card" refunds that never reach a bank card.
class AmazonAccount::GiftCardPageParser < AmazonAccount::PageParser
  def rows
    doc.css("tr").filter_map do |tr|
      cells = tr.css("td").map { |td| td.text.gsub(/[[:space:]]+/, " ").strip }
      next if cells.size < 3

      date = parse_date(cells[0]) or next
      amount = parse_money(cells[2]) or next
      { date: date, description: cells[1], amount: amount, order_number: cells[1][ORDER_NUMBER, 1] }
    end
  end

  def import!
    created = 0
    seen = Hash.new(0)
    found = rows.each do |row|
      refund = row[:description].match?(/refund/i) || row[:amount].positive?
      key = [ row[:date], row[:amount], row[:description] ].join("|")
      seen[key] += 1
      event = amazon_account.payment_events.find_or_initialize_by(
        fingerprint: Digest::SHA256.hexdigest("gift_card|#{key}|#{seen[key]}")
      )
      created += 1 if event.new_record?
      event.update!(
        source: "gift_card", kind: refund ? "refund" : "charge", occurred_on: row[:date],
        amount: row[:amount].abs, payment_method: "Gift Card", order_number: row[:order_number],
        merchant_label: row[:description]
      )
    end.size

    Result.new(found: found, created: created)
  end
end
