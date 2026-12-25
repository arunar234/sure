# frozen_string_literal: true

balance_money = account.balance_money
cash_balance_money = account.cash_balance_money

json.id account.id
json.name account.name
json.balance balance_money.format
json.balance_cents((balance_money.amount * balance_money.currency.minor_unit_conversion).round(0).to_i)
json.cash_balance cash_balance_money.format
json.cash_balance_cents((cash_balance_money.amount * cash_balance_money.currency.minor_unit_conversion).round(0).to_i)
json.currency account.currency
json.classification account.classification
json.account_type account.accountable_type&.underscore
json.subtype account.subtype
json.status account.status
json.exclude_from_net_worth account.exclude_from_net_worth?
json.exclude_from_reports account.exclude_from_reports?
json.linked account.linked?
# Plaid's details for the account, when linked through Plaid
provider_account = account.account_providers.find { |ap| ap.provider_type == "PlaidAccount" }&.provider
json.mask provider_account&.mask
json.available_balance provider_account&.available_balance&.to_f
# A credit card's current bill; null for other accounts, or when nothing is known
if (card = CreditCard::StatementDetails.for(account))
  json.card do
    json.bill_known card.bill_known?
    json.statement_balance card.statement_balance&.to_f
    json.statement_remaining card.statement_remaining&.to_f
    json.statement_date card.statement_date
    json.minimum_payment card.minimum_payment&.to_f
    json.due_date card.due_date
    json.apr card.apr&.to_f
    json.last_payment_amount card.last_payment_amount&.to_f
    json.last_payment_date card.last_payment_date
    json.overdue card.overdue?
    json.credit_limit card.credit_limit&.to_f
  end
else
  json.card nil
end
json.provider_name account.provider_name
json.syncing account.syncing?
json.last_synced_at account.last_synced_at&.iso8601
json.institution_name account.institution_name
json.institution_domain account.institution_domain
json.created_at account.created_at.iso8601
json.updated_at account.updated_at.iso8601
