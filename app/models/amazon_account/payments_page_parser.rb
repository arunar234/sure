# Parses amazon.com/cpe/yourpayments/transactions. The page lists dated groups of
# rows; each row names a payment method ("Visa ****1234"), an amount ("-$41.43",
# or "+$13.24" for a refund), an order link ("Order #114-…" / "Refund: Order #…")
# and a merchant label ("AMZN Mktp US"). An "In Progress" group precedes
# "Completed"; rows under it are pending.
class AmazonAccount::PaymentsPageParser < AmazonAccount::PageParser
  METHOD = /\*{2,}\s?(\d{4})\b|gift card|reward points|amazon balance/i
  AMOUNT_ONLY = /\A[+-]\s?\$[\d,]+\.\d{2}\z/

  def rows
    rows = []
    date = nil
    pending = false
    current = nil

    lines_of.each do |line|
      case line
      when /\Ain progress\z/i then pending = true
      when /\Acompleted\z/i then pending = false
      when DATE
        date = parse_date(line)
        current = nil
      when AMOUNT_ONLY
        current[:amount] = parse_money(line) if current && current[:amount].nil?
      when ORDER_NUMBER
        next unless current

        current[:order_number] ||= line[ORDER_NUMBER, 1]
        current[:refund] = true if line.match?(/refund/i)
      else
        if date && line.length < 80 && line.match?(METHOD)
          current = { date: date, method: line, pending: pending }
          rows << current
        elsif current && current[:merchant].nil? && current[:amount]
          current[:merchant] = line
        end
      end
    end

    rows.select { |r| r[:amount] }
  end

  def import!
    created = 0
    seen = Hash.new(0)
    found = rows.each do |row|
      refund = row[:refund] || row[:amount].positive?
      attrs = {
        source: "payments",
        kind: refund ? "refund" : "charge",
        occurred_on: row[:date],
        amount: row[:amount].abs,
        payment_method: row[:method],
        card_last4: row[:method][/(\d{4})\z/, 1] || row[:method][/\*+\s?(\d{4})/, 1],
        order_number: row[:order_number],
        merchant_label: row[:merchant],
        pending: row[:pending]
      }
      key = attrs.values_at(:kind, :occurred_on, :amount, :card_last4, :order_number).join("|")
      seen[key] += 1
      fingerprint = Digest::SHA256.hexdigest("payments|#{key}|#{seen[key]}")

      event = amazon_account.payment_events.find_or_initialize_by(fingerprint: fingerprint)
      created += 1 if event.new_record?
      event.update!(attrs)
    end.size

    Result.new(found: found, created: created)
  end
end
