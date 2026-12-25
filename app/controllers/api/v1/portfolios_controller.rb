# frozen_string_literal: true

#   GET /api/v1/portfolio  every investment, added up across accounts
class Api::V1::PortfoliosController < Api::V1::BaseController
  before_action -> { authorize_scope!(:read) }

  def show
    render json: InvestmentStatement::Overview.new(current_resource_owner.family, user: current_resource_owner)
  end
end
