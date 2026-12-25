# frozen_string_literal: true

#   GET /api/v1/recaps/2026-11  that month as a short story
class Api::V1::RecapsController < Api::V1::BaseController
  before_action -> { authorize_scope!(:read) }

  def show
    month = parse_date("#{params[:id]}-01")
    return render_validation_error("Pick a month up to this one, as YYYY-MM") unless month && month <= current_resource_owner.family.local_date

    render json: MonthlyRecap.new(current_resource_owner.family, user: current_resource_owner, month: month)
  end
end
