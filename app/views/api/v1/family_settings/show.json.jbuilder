# frozen_string_literal: true

json.id @family.id
json.name @family.name
json.currency @family.currency
json.locale @family.locale
json.date_format @family.date_format
json.country @family.country
json.timezone @family.timezone
json.month_start_day @family.month_start_day
json.moniker @family.moniker
json.default_account_sharing @family.default_account_sharing
json.custom_enabled_currencies @family.custom_enabled_currencies?
json.enabled_currencies @family.enabled_currency_codes
json.created_at @family.created_at.iso8601
json.updated_at @family.updated_at.iso8601
json.investment_contributions_as_spending @family.investment_contributions_as_spending
json.options do
  json.date_formats Family::DATE_FORMATS.map { |label, value| { label: label, value: value } }
  json.timezones ActiveSupport::TimeZone.all.map { |zone| { label: zone.to_s, value: zone.tzinfo.name } }.uniq { |zone| zone[:value] }
end
