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
  # amazon-orders library. Each row claims one saved event, so two equal
  # charges on one day stay two events and re-reading a page adds nothing.
  # Amazon doesn't always show the card's digits; a row without them is still
  # the same payment as a saved one with them.
  def self.record!(amazon_account, rows)
    created = 0
    claimed = []
    rows.each do |row|
      refund = row[:refund] || row[:amount].positive?
      same = { source: "payments", kind: refund ? "refund" : "charge", occurred_on: row[:date],
               amount: row[:amount].abs, order_number: row[:order_number] }
      last4 = row[:method][/(\d{4})\z/, 1] || row[:method][/\*+\s?(\d{4})/, 1]

      saved = amazon_account.payment_events.where(same).where.not(id: claimed).order(:created_at).to_a
      saved.select! { |e| e.card_last4.nil? || e.card_last4 == last4 } if last4
      event = saved.find { |e| e.card_last4 == last4 } || saved.first
      event ||= amazon_account.payment_events.new(same.merge(fingerprint: next_fingerprint(amazon_account, same, last4)))

      created += 1 if event.new_record?
      event.assign_attributes(payment_method: row[:method], card_last4: last4) if last4 || event.card_last4.nil?
      event.update!(merchant_label: row[:merchant], pending: row[:pending] || false)
      claimed << event.id
    end

    AmazonAccount::PageParser::Result.new(found: rows.size, created: created)
  end

  def self.next_fingerprint(amazon_account, same, last4)
    key = [ *same.values_at(:kind, :occurred_on, :amount), last4, same[:order_number] ].join("|")
    (1..).lazy.map { |n| Digest::SHA256.hexdigest("payments|#{key}|#{n}") }
         .find { |fingerprint| !amazon_account.payment_events.exists?(fingerprint: fingerprint) }
  end
  private_class_method :next_fingerprint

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
