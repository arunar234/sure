# Parses amazon.com/cpe/yourpayments/transactions. Each row has a date, a
# payment method ("Prime Store Card •••• 6699"), an amount ("-$41.43", or
# "+$13.24" for a refund), an order ("Order #114-…") and a statement descriptor
# ("AMZN Mktp US", "Whole Foods KRK 10655").
#
# The current page renders each row as a [data-testid=transaction-link] block
# and embeds the first rows as JSON in __NEXT_DATA__, which is all a plain
# fetch without JavaScript sees. The older page listed dated groups of rows
# under "In Progress" (pending) and "Completed" headings.
class AmazonAccount::PaymentsPageParser < AmazonAccount::PageParser
  METHOD = /\*{2,}\s?(\d{4})\b|gift card|reward points|amazon balance/i
  AMOUNT_ONLY = /\A[+-]\s?\$[\d,]+\.\d{2}\z/
  SHORT_DATE = /\A(?:#{Date::ABBR_MONTHNAMES.compact.join("|")})[a-z]* \d{1,2}, \d{4}\z/
  ORDER_REF = /Order #\s*([\w-]+)/
  PENDING_STATUS = /pending|in progress|authori[sz]/i

  def initialize(amazon_account, html)
    @next_data = html.to_s[%r{<script[^>]*id="__NEXT_DATA__"[^>]*>(.*?)</script>}m, 1]
    super
  end

  def rows
    block_rows.presence || json_rows.presence || legacy_rows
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

  private
    def block_rows
      doc.css('[data-testid="transaction-link"]').filter_map do |block|
        lines = lines_of(block)
        date = lines.find { |l| l.match?(SHORT_DATE) || l.match?(DATE) }
        amount = lines.find { |l| l.match?(AMOUNT_ONLY) }
        next unless date && amount

        name = block.at('[data-testid="method-details-name"]')&.text&.squish
        number = block.at('[data-testid="method-details-number"]')&.text&.squish
        status = lines[lines.index(amount) + 1].to_s
        date_index = lines.index(date)
        merchant = lines[(date_index + 1)...lines.index(amount)].find do |l|
          ![ "·", name, number ].include?(l) && !l.match?(ORDER_REF) && !l.match?(/\A[•*]+\z/)
        end

        build_row(date: date, amount: amount, method_name: name, last4: number, merchant: merchant,
                  order_ref: lines.find { |l| l.match?(ORDER_REF) }, status: status)
      end
    end

    def json_rows
      return [] if @next_data.blank?

      list = JSON.parse(@next_data).dig("props", "pageProps", "state", "transactionResponseState", "visibleTransactionResponse", "transactionList")
      Array(list).filter_map do |t|
        method = t.dig("paymentMethodDisplayStringData") || {}
        build_row(date: t["formattedDate"], amount: t["formattedAmount"], method_name: method["paymentMethodName"],
                  last4: method.dig("paymentMethodNumber", "lastDigits"), merchant: t["statementDescriptor"],
                  order_ref: Array(t["orderData"]).first&.dig("orderDisplayString"),
                  status: [ t.dig("statusInfo", "label"), t.dig("statusInfo", "status") ].join(" "))
      end
    rescue JSON::ParserError
      []
    end

    def build_row(date:, amount:, method_name:, last4:, merchant:, order_ref:, status:)
      parsed_date = parse_date(date.to_s) || parse_short_date(date.to_s)
      money = parse_money(amount.to_s)
      return nil unless parsed_date && money

      method = [ method_name.presence || "Unknown", (last4.present? ? "****#{last4}" : nil) ].compact.join(" ")
      {
        date: parsed_date,
        amount: money,
        method: method,
        merchant: merchant.presence,
        order_number: order_ref.to_s[ORDER_REF, 1],
        refund: status.to_s.match?(/refund/i),
        pending: status.to_s.match?(PENDING_STATUS)
      }
    end

    def parse_short_date(text)
      Date.strptime(text.strip, "%b %d, %Y")
    rescue Date::Error, ArgumentError
      nil
    end

    def legacy_rows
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
end
