# frozen_string_literal: true

#   GET /api/v1/tax_years/:year         totals, and what to check
#   GET /api/v1/tax_years/:year/export  the same as a zip of spreadsheets
# account_ids[] picks the investment accounts; without it, the taxable ones.
class Api::V1::TaxYearsController < Api::V1::BaseController
  before_action -> { authorize_scope!(:read) }
  before_action :set_year

  def show
    StockVest::Detector.new(current_resource_owner.family).run!
    unknown = @year.sales_without_cost
    render json: {
      year: @year.year,
      accounts: @year.investment_accounts.map { |a| { id: a.id, name: a.name, included: @year.included_accounts.include?(a) } },
      sales: { count: @year.sales.size, proceeds: @year.sales.sum(&:proceeds).to_f, known_gain: @year.known_gain.to_f, unknown_count: unknown.size, unknown_proceeds: unknown.sum(&:proceeds).to_f },
      dividends: total(@year.dividends), interest: total(@year.interest), withheld: total(@year.withheld),
      vests: { count: @year.vests.size, value: @year.vests.filter_map(&:value).sum.to_f, tax_withheld: @year.vests.filter_map(&:tax_withheld).sum.to_f },
      spending: @year.spending.first(12).map { |name, amount| { name: name, amount: amount.to_f } },
      tagged: total(@year.tagged).merge(count: @year.tagged.size)
    }
  end

  def export
    export = TaxYear::Export.new(@year)
    send_data export.to_zip, filename: export.filename, type: "application/zip"
  end

  private
    def set_year
      return render_validation_error("Pick a year between 2000 and now") unless params[:id].to_s.match?(/\A20\d\d\z/) && params[:id].to_i <= Date.current.year

      @year = TaxYear.new(current_resource_owner.family, user: current_resource_owner, year: params[:id], account_ids: params.key?(:account_ids) ? Array(params[:account_ids]).map(&:to_s) : nil)
    end

    def total(items)
      { total: items.sum(&:amount).to_f }
    end
end
