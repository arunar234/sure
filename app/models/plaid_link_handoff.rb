# A short-lived, signed pass that lets the iPhone app open Plaid Link in an
# in-app browser, which has no web session of its own. It names the user and
# what to do: connect a new bank (with an account type) or update a connection.
class PlaidLinkHandoff
  PURPOSE = :mobile_plaid_link
  LIFETIME = 30.minutes
  ACCOUNTABLE_TYPES = %w[Depository CreditCard Investment Loan].freeze

  attr_reader :user, :accountable_type, :plaid_item

  # add_accounts: in update mode, let the person pick accounts opened since
  # they first connected (a new card at the same bank).
  def self.issue(user:, accountable_type: nil, plaid_item: nil, add_accounts: false)
    data = { "u" => user.id, "t" => accountable_type, "i" => plaid_item&.id, "a" => (add_accounts && plaid_item ? true : nil) }.compact
    verifier.generate(data, expires_in: LIFETIME, purpose: PURPOSE)
  end

  # nil when the token is forged, expired, or its user or connection is gone.
  def self.find(token)
    data = verifier.verified(token.to_s, purpose: PURPOSE)
    return nil unless data.is_a?(Hash)

    user = User.find_by(id: data["u"])
    return nil unless user&.active?

    item = data["i"] && user.family.plaid_items.find_by(id: data["i"])
    return nil if data["i"] && item.nil?

    new(user: user, accountable_type: data["t"], plaid_item: item, add_accounts: data["a"] == true)
  end

  def self.verifier
    Rails.application.message_verifier(PURPOSE)
  end

  def initialize(user:, accountable_type:, plaid_item:, add_accounts: false)
    @user = user
    @accountable_type = accountable_type.presence_in(ACCOUNTABLE_TYPES) || "Depository"
    @plaid_item = plaid_item
    @add_accounts = add_accounts && plaid_item.present?
  end

  def add_accounts?
    @add_accounts
  end

  def update?
    plaid_item.present?
  end

  def family
    user.family
  end

  # Mirrors the web's connector rules: admins connect and manage anything; a
  # member connects their own banks and manages the connections they own.
  def allowed?
    return plaid_item.manageable_by?(user) if update?

    user.admin? || (PlaidItem.member_connectable? && user.member?)
  end
end
