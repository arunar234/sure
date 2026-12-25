# frozen_string_literal: true

#   GET    /api/v1/stock_vests          past and upcoming vests, with today's value and tax held back
#   POST   /api/v1/stock_vests          add an upcoming vest
#   PATCH  /api/v1/stock_vests/:id      correct one
#   DELETE /api/v1/stock_vests/:id      remove one
#   POST   /api/v1/stock_vests/project  { symbol } continue the pattern of past vests
class Api::V1::StockVestsController < Api::V1::BaseController
  before_action -> { authorize_scope!(:read) }, only: :index
  before_action -> { authorize_scope!(:read_write) }, except: :index
  before_action :reject_guest_writes!, except: :index
  before_action :set_vest, only: %i[update destroy]

  # The IRS rate for stock pay under $1M, plus Medicare; used until a real
  # vest shows what the employer takes.
  DEFAULT_WITHHOLDING = 0.2345.to_d

  def index
    StockVest::Detector.new(family).run!
    vests = family.stock_vests.order(:vests_on).to_a
    symbols = (vests.map(&:symbol) + unvested_shares.keys).uniq

    render json: {
      today: today,
      grants: symbols.map do |symbol|
        rows = vests.select { |vest| vest.symbol == symbol }
        price = latest_price(symbol)
        rate = rows.reverse.filter_map(&:withholding_rate).first || DEFAULT_WITHHOLDING
        {
          symbol: symbol,
          price: price&.price&.to_f, price_date: price&.date,
          withholding_rate: rate.round(4).to_f,
          withholding_known: rows.any?(&:withholding_rate),
          unvested_shares: unvested_shares[symbol]&.to_f,
          can_project: rows.count { |vest| vest.source == "detected" } > 1,
          vests: rows.map { |vest| vest_json(vest) }
        }
      end
    }
  end

  def create
    vest = family.stock_vests.new(vest_params.merge(source: "manual"))
    vest.save ? render(json: vest_json(vest), status: :created) : render_validation_error(vest.errors.full_messages.to_sentence)
  end

  def update
    # A corrected projection is a fact now, so projecting again leaves it alone.
    source = @vest.source == "projected" ? "manual" : @vest.source
    @vest.update(vest_params.except(:symbol).merge(source: source)) ? render(json: vest_json(@vest)) : render_validation_error(@vest.errors.full_messages.to_sentence)
  end

  def destroy
    @vest.destroy!
    head :no_content
  end

  def project
    symbol = params.require(:symbol).to_s.upcase
    unvested = unvested_shares[symbol]
    return render_validation_error("No unvested #{symbol} shares in your accounts to schedule") unless unvested&.positive?

    projection = StockVest::Projection.new(family, symbol: symbol, unvested: unvested, today: today)
    return render_validation_error("Not enough past vests to see a pattern. Add the dates yourself.") if projection.rows.empty?

    projection.save!
    index
  end

  private
    def family
      current_resource_owner.family
    end

    def today
      family.local_date
    end

    def set_vest
      @vest = family.stock_vests.find(params[:id])
    end

    def vest_params
      params.require(:stock_vest).permit(:symbol, :vests_on, :shares)
    end

    # Unvested units arrive as a holding named for the grant ("AMAZON.RSU"),
    # not the stock, so match it to a stock that has vested before.
    def unvested_shares
      @unvested_shares ||= begin
        rows = Holding.joins(:security, :account).where(accounts: { family_id: family.id }).where("securities.ticker ~* '\\mRSU'")
                      .select("DISTINCT ON (holdings.account_id, holdings.security_id) holdings.*").order("holdings.account_id, holdings.security_id, holdings.date DESC").includes(:security)
        known = family.stock_vests.distinct.pluck(:symbol)
        rows.each_with_object({}) do |holding, totals|
          company = holding.security.ticker.split(".").first
          symbol = known.find { |s| s == company || Security.find_by(ticker: s)&.name.to_s.upcase.start_with?(company) } || (known.one? ? known.first : nil)
          totals[symbol] = totals[symbol].to_d + holding.qty if symbol
        end
      end
    end

    def latest_price(symbol)
      Security::Price.joins(:security).where(securities: { ticker: symbol }).order(date: :desc).first
    end

    def vest_json(vest)
      vest.slice(:id, :symbol, :vests_on, :source).merge(shares: vest.shares.to_f, price: vest.price&.to_f, value: vest.value&.to_f, tax_withheld: vest.tax_withheld&.to_f)
    end
end
