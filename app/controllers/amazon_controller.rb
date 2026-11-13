class AmazonController < ApplicationController
  TABS = %w[reconcile orders payments].freeze
  RANGES = { "1m" => 1.month, "3m" => 3.months, "6m" => 6.months, "1y" => 1.year, "all" => nil }.freeze
  ORDER_FILTERS = %w[all returns whole_foods cancelled].freeze

  def show
    @amazon_accounts = Current.family.amazon_accounts.order(:name)
    @tab = TABS.include?(params[:tab]) ? params[:tab] : "reconcile"
    @range = RANGES.key?(params[:range]) ? params[:range] : "3m"
    @selected_account = @amazon_accounts.find_by(id: params[:account]) || @amazon_accounts.first
    captures = AmazonPageCapture.where(amazon_account: @amazon_accounts)
    @capture_count = captures.count
    @recent_captures = captures.order(created_at: :desc).limit(25).includes(:amazon_account)

    case @tab
    when "reconcile"
      @include_store_card = params[:store_card] != "0"
      @reconciliation = AmazonAccount::Reconciliation.new(Current.family, include_store_card: @include_store_card)
      @bucket = AmazonAccount::Reconciliation::BUCKETS.map(&:to_s).include?(params[:bucket]) ? params[:bucket].to_sym : default_bucket
    when "orders"
      @order_filter = ORDER_FILTERS.include?(params[:filter]) ? params[:filter] : "all"
      @orders = filtered_orders
    when "payments"
      @events = @selected_account ? in_range(@selected_account.payment_events, :occurred_on).order(occurred_on: :desc, created_at: :asc) : AmazonPaymentEvent.none
    end
  end

  def reparse
    Current.family.amazon_accounts.each(&:reparse_all!)
    redirect_to amazon_path(tab: params[:tab]), notice: t(".done")
  end

  private
    def default_bucket
      AmazonAccount::Reconciliation::BUCKETS.find { |b| @reconciliation.counts[b].positive? } || :not_shipped
    end

    def in_range(scope, column)
      span = RANGES[@range]
      span ? scope.where(column => span.ago.to_date..) : scope
    end

    def filtered_orders
      return AmazonOrder.none unless @selected_account

      orders = in_range(@selected_account.orders, :ordered_on).chronological
      case @order_filter
      when "returns" then orders.select(&:returns?)
      when "whole_foods" then orders.where(whole_foods: true)
      when "cancelled" then orders.where(cancelled: true)
      else orders
      end
    end
end
