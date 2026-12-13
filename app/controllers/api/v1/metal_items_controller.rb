# frozen_string_literal: true

# Physical gold, silver and platinum the family owns.
#
#   GET    /api/v1/metal_items       items with today's value, spot prices and totals
#   POST   /api/v1/metal_items       add an item
#   PATCH  /api/v1/metal_items/:id   change one
#   DELETE /api/v1/metal_items/:id   remove one (sold, lost, given away)
class Api::V1::MetalItemsController < Api::V1::BaseController
  before_action -> { authorize_scope!(:read) }, only: :index
  before_action -> { authorize_scope!(:read_write) }, only: %i[create update destroy]
  before_action :reject_guest_writes!, only: %i[create update destroy]
  before_action :set_item, only: %i[update destroy]

  def index
    items = family.metal_items.includes(:account).order(:metal, :bought_on).to_a
    spot = MetalItem::METALS.keys.index_with { |metal| spot_for(metal) }

    render json: {
      currency: "USD",
      spot: spot.transform_values { |s| s && { price: s.price.to_f, date: s.date } },
      items: items.map { |item| item_json(item, spot[item.metal]&.price) },
      total_value: items.sum { |item| item.value_at(spot[item.metal]&.price) || 0 }.to_f,
      total_paid: items.filter_map(&:paid_amount).sum.to_f
    }
  end

  def create
    attrs = item_params
    account = MetalItem.account_for(family, attrs[:metal].to_s) if MetalItem::METALS.key?(attrs[:metal].to_s)
    item = family.metal_items.new(attrs.merge(account: account))

    if item.save
      revalue(item.account, item.metal)
      render json: item_json(item, spot_for(item.metal)&.price), status: :created
    else
      render_validation_error(item.errors.full_messages.to_sentence)
    end
  end

  def update
    attrs = item_params.except(:metal)
    if @item.update(attrs)
      revalue(@item.account, @item.metal)
      render json: item_json(@item, spot_for(@item.metal)&.price)
    else
      render_validation_error(@item.errors.full_messages.to_sentence)
    end
  end

  def destroy
    account = @item.account
    @item.destroy!
    revalue(account, @item.metal)
    head :no_content
  end

  private
    def family
      current_resource_owner.family
    end

    def set_item
      @item = family.metal_items.find(params[:id])
    end

    def item_params
      params.require(:metal_item).permit(:metal, :description, :weight, :unit, :purity, :paid_amount, :bought_on)
    end

    def revalue(account, metal)
      MetalItem::Valuer.new(account, metal).rebuild!
    end

    # Today's price was imported by the valuer or the 15-minute job; an item
    # added before either has run falls back to the latest stored price.
    def spot_for(metal)
      security = Security.find_by(ticker: MetalItem::METALS.fetch(metal)[:ticker], exchange_operating_mic: nil)
      security&.prices&.order(date: :desc)&.first
    end

    def item_json(item, price)
      {
        id: item.id,
        metal: item.metal,
        description: item.description,
        weight: item.weight.to_f,
        unit: item.unit,
        purity: item.purity.to_f,
        pure_troy_ounces: item.pure_troy_ounces.round(4).to_f,
        paid_amount: item.paid_amount&.to_f,
        bought_on: item.bought_on,
        value: item.value_at(price)&.to_f,
        account_id: item.account_id
      }
    end
end
