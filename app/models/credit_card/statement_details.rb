# What a card's bank says about its current bill: statement balance, minimum
# payment, due date, APR and last payment. Read from Plaid's liabilities data
# when the connection shares it, otherwise from what was typed on the card.
class CreditCard::StatementDetails
  def self.for(account)
    return nil unless account.accountable_type == "CreditCard"

    details = new(account)
    details.any? ? details : nil
  end

  def initialize(account)
    @account = account
    @card = account.accountable
  end

  def any?
    [ statement_balance, minimum_payment, due_date, apr, credit_limit ].any?(&:present?)
  end

  # Whether the bank reported the bill itself, not just the limit.
  def bill_known?
    credit.present?
  end

  def statement_balance
    credit["last_statement_balance"]&.to_d
  end

  def statement_date
    parse_date(credit["last_statement_issue_date"])
  end

  def minimum_payment
    (credit["minimum_payment_amount"] || @card.minimum_payment)&.to_d
  end

  def due_date
    parse_date(credit["next_payment_due_date"]) || @card.next_payment_due_date
  end

  def apr
    purchase = Array(credit["aprs"]).find { |entry| entry["apr_type"] == "purchase_apr" }
    (purchase&.dig("apr_percentage") || @card.apr)&.to_d
  end

  def last_payment_amount
    credit["last_payment_amount"]&.to_d
  end

  def last_payment_date
    parse_date(credit["last_payment_date"])
  end

  def overdue?
    credit["is_overdue"] == true
  end

  # What is left of the statement once a payment made since it closed is
  # taken off. The bank reports only the latest payment.
  def statement_remaining
    return nil unless statement_balance

    paid = last_payment_date && statement_date && last_payment_date > statement_date ? last_payment_amount.to_d : 0
    [ statement_balance - paid, 0 ].max
  end

  def credit_limit
    plaid_account&.raw_payload&.dig("balances", "limit")&.to_d
  end

  private
    def credit
      @credit ||= plaid_account&.raw_liabilities_payload&.dig("credit") || {}
    end

    def plaid_account
      return @plaid_account if defined?(@plaid_account)

      @plaid_account = @account.account_providers.find { |ap| ap.provider_type == "PlaidAccount" }&.provider
    end

    def parse_date(value)
      Date.iso8601(value.to_s) if value.present?
    rescue Date::Error
      nil
    end
end
