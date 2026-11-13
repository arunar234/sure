class AmazonPaymentEvent < ApplicationRecord
  SOURCES = %w[payments gift_card].freeze
  KINDS = %w[charge refund].freeze

  belongs_to :amazon_account

  validates :source, inclusion: { in: SOURCES }
  validates :kind, inclusion: { in: KINDS }

  scope :refunds, -> { where(kind: "refund") }
  scope :charges, -> { where(kind: "charge") }

  def gift_card?
    source == "gift_card" || payment_method.to_s.match?(/gift card/i)
  end

  def store_card?
    payment_method.to_s.match?(/store card|synchrony/i)
  end
end
