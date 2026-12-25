# Which alerts a person wants and at what amounts, kept in User#preferences.
class Alert::Settings
  DEFAULTS = {
    "large_charge" => true, "payment_due" => true, "refund_missing" => true, "connection_broken" => true, "low_balance" => true,
    "large_charge_over" => 200, "low_balance_under" => 500,
    # Off keeps amounts and names out of the notification itself
    "show_details" => true
  }.freeze

  def self.for(user)
    new(user)
  end

  def initialize(user)
    @user = user
  end

  def to_h
    DEFAULTS.merge((@user.preferences || {}).fetch("alerts", {}).slice(*DEFAULTS.keys))
  end

  def [](key)
    to_h[key.to_s]
  end

  def wants?(kind)
    self[kind] == true
  end

  def update!(changes)
    clean = changes.to_h.stringify_keys.slice(*DEFAULTS.keys).to_h do |key, value|
      [ key, DEFAULTS[key].is_a?(Integer) ? value.to_i.clamp(1, 1_000_000) : ActiveModel::Type::Boolean.new.cast(value) == true ]
    end
    @user.with_locked_preferences { |prefs| prefs["alerts"] = DEFAULTS.merge(prefs["alerts"] || {}).merge(clean) }
    self
  end
end
