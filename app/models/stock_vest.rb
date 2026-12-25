# Shares from a stock grant vesting on a day: past ones read from the
# brokerage (StockVest::Detector), upcoming ones projected from their pattern
# (StockVest::Projection) or typed in.
class StockVest < ApplicationRecord
  SOURCES = %w[detected projected manual].freeze

  belongs_to :family

  normalizes :symbol, with: ->(symbol) { symbol.to_s.strip.upcase }

  validates :symbol, presence: true, length: { maximum: 12 }
  validates :vests_on, presence: true, uniqueness: { scope: %i[family_id symbol shares], message: "already has a vest of that many shares" }
  validates :shares, numericality: { greater_than: 0 }
  validates :source, inclusion: { in: SOURCES }

  scope :past, ->(today = Date.current) { where(vests_on: ..today) }
  scope :upcoming, ->(today = Date.current) { where("vests_on > ?", today) }

  def value
    price && shares * price
  end

  # Share of the value the employer withheld for tax.
  def withholding_rate
    tax_withheld && value&.positive? ? (tax_withheld / value) : nil
  end
end
