# A physical gold, silver or platinum item: a coin, bar or piece of jewelry,
# valued by the weight of pure metal in it at today's spot price. Items of one
# metal share an "Other asset" account whose balance follows their value.
class MetalItem < ApplicationRecord
  GRAMS_PER_TROY_OUNCE = 31.1034768.to_d
  METALS = {
    "gold" => { name: "Gold", ticker: "GC=F" },
    "silver" => { name: "Silver", ticker: "SI=F" },
    "platinum" => { name: "Platinum", ticker: "PL=F" }
  }.freeze
  # Grams in one of each unit; a tola is the 11.66 g unit used for gold in South Asia.
  UNITS = { "g" => 1.to_d, "ozt" => GRAMS_PER_TROY_OUNCE, "tola" => 11.6638038.to_d, "kg" => 1000.to_d }.freeze

  belongs_to :family
  belongs_to :account

  validates :metal, inclusion: { in: METALS.keys }
  validates :unit, inclusion: { in: UNITS.keys }
  validates :description, presence: true, length: { maximum: 120 }
  validates :weight, numericality: { greater_than: 0 }
  validates :purity, numericality: { greater_than: 0, less_than_or_equal_to: 1 }
  validates :paid_amount, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :bought_on, presence: true
  validate :bought_on_not_in_future
  validate :account_in_family

  def self.security_for(metal)
    spec = METALS.fetch(metal)
    Security.find_or_create_by!(ticker: spec[:ticker], exchange_operating_mic: nil) do |security|
      security.name = "#{spec[:name]} spot (per troy oz)"
      security.price_provider = "yahoo_finance"
      security.offline = false
    end
  end

  # Finds or creates the account that holds this family's items of `metal`.
  def self.account_for(family, metal)
    existing = family.metal_items.where(metal: metal).first&.account
    return existing if existing

    family.accounts.create_and_sync(
      {
        name: "#{METALS.fetch(metal)[:name]} (physical)",
        balance: 0,
        currency: "USD",
        accountable_type: "OtherAsset",
        accountable_attributes: {}
      },
      skip_initial_sync: true
    )
  end

  def pure_troy_ounces
    weight * UNITS.fetch(unit) * purity / GRAMS_PER_TROY_OUNCE
  end

  def value_at(price)
    price.nil? ? nil : (pure_troy_ounces * price).round(2)
  end

  private
    def bought_on_not_in_future
      errors.add(:bought_on, "can't be in the future") if bought_on && bought_on > Date.current
    end

    def account_in_family
      errors.add(:account, "must belong to the family") if account && family && account.family_id != family_id
    end
end
