# frozen_string_literal: true

# Returns the family's balance sheet data (net worth, assets, liabilities)
# with all monetary values converted to the family's primary currency.
class Api::V1::BalanceSheetController < Api::V1::BaseController
  before_action :ensure_read_scope

  # GET /api/v1/balance_sheet
  # Returns net worth, total assets, and total liabilities as Money objects.
  def show
    family = current_resource_owner.family
    balance_sheet = family.balance_sheet

    payload = {
      currency: family.currency,
      net_worth: balance_sheet.net_worth_money.as_json,
      assets: balance_sheet.assets.total_money.as_json,
      liabilities: balance_sheet.liabilities.total_money.as_json
    }
    payload[:net_worth_series] = net_worth_series(balance_sheet) if params[:period].present?

    render json: payload
  rescue Period::InvalidKeyError
    render json: { error: "invalid_period", message: "Unknown period" }, status: :unprocessable_entity
  end

  private
    # Net worth over ?period= (a Period key such as last_30_days), for the
    # app's chart: [{ date, value }], value in the family currency.
    def net_worth_series(balance_sheet)
      series = balance_sheet.net_worth_series(period: Period.from_key(params[:period]))
      {
        period: params[:period],
        values: series.values.map { |v| { date: v.date, value: v.value.amount.to_f } }
      }
    end

    def ensure_read_scope
      authorize_scope!(:read)
    end
end
