# frozen_string_literal: true

#   GET /api/v1/cash_forecast?days=45  cash today, and what is due in and out of it
class Api::V1::CashForecastsController < Api::V1::BaseController
  before_action -> { authorize_scope!(:read) }

  def show
    render json: CashForecast.new(current_resource_owner.family, user: current_resource_owner, days: params[:days].presence || CashForecast::DEFAULT_DAYS)
  end
end
