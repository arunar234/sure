class AmazonPaymentEvent < ApplicationRecord
  SOURCES = %w[payments gift_card].freeze
  KINDS = %w[charge refund].freeze

  belongs_to :amazon_account

  validates :source, inclusion: { in: SOURCES }
  validates :kind, inclusion: { in: KINDS }

  scope :refunds, -> { where(kind: "refund") }
  scope :charges, -> { where(kind: "charge") }

  # Saves payment rows ({ date:, amount: signed, method:, merchant:,
  # order_number:, refund:, pending: }) from either the captured page or the
  # amazon-orders library. The fingerprint counts identical rows, so two equal
  # charges on one day stay two events and re-reading a page adds nothing.
  def self.record!(amazon_account, rows)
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
        pending: row[:pending] || false
      }
      key = attrs.values_at(:kind, :occurred_on, :amount, :card_last4, :order_number).join("|")
      seen[key] += 1
      fingerprint = Digest::SHA256.hexdigest("payments|#{key}|#{seen[key]}")

      event = amazon_account.payment_events.find_or_initialize_by(fingerprint: fingerprint)
      created += 1 if event.new_record?
      event.update!(attrs)
    end.size

    AmazonAccount::PageParser::Result.new(found: found, created: created)
  end

  # Refunded to something other than a card: gift card balance, store card
  # points or a voucher, so no card credit will ever post for it.
  def off_card?
    gift_card? || payment_method.to_s.match?(/points|voucher|amazon balance/i)
  end

  def gift_card?
    source == "gift_card" || payment_method.to_s.match?(/gift card/i)
  end

  def store_card?
    payment_method.to_s.match?(/store card|synchrony/i)
  end
end
