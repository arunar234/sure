# frozen_string_literal: true

# Amazon refund reconciliation for the native mobile app.
#
#   GET  /api/v1/amazon           reconciliation summary + rows, Amazon accounts, sync log
#   POST /api/v1/amazon/captures  a page captured by the app's Amazon browser
#   POST /api/v1/amazon/reparse   re-read every stored page (after parser fixes)
#   POST /api/v1/amazon/session   the app's Amazon cookies, so the server can sync on its own
#   POST /api/v1/amazon/sync      fetch new orders and payments now
class Api::V1::AmazonController < Api::V1::BaseController
  include ActionView::Helpers::DateHelper

  before_action -> { authorize_scope!(:read) }, only: :show
  before_action -> { authorize_scope!(:write) }, only: [ :captures, :reparse, :save_session, :sync ]
  before_action :reject_guest_writes!, only: [ :captures, :reparse, :save_session, :sync ]

  SYNC_COOLDOWN = 2.minutes
  RECENT_ORDERS = 40

  def show
    accounts = family.amazon_accounts.order(:name).to_a
    rec = AmazonAccount::Reconciliation.new(family, include_store_card: params[:store_card] != "0")
    captures = AmazonPageCapture.where(amazon_account: accounts).order(created_at: :desc).limit(25).includes(:amazon_account)

    render json: {
      accounts: accounts.map { |a| account_json(a) },
      include_store_card: rec.include_store_card,
      currency: "USD",
      money_at_risk: rec.money_at_risk.to_f,
      not_shipped_total: rec.not_shipped_total.to_f,
      buckets: AmazonAccount::Reconciliation::BUCKETS.map { |b| bucket_json(b, rec.counts[b]) },
      rows: rec.rows.map { |row| row_json(row) },
      recent_captures: captures.map { |c| capture_json(c) },
      recent_orders: AmazonOrder.where(amazon_account: accounts).chronological.limit(RECENT_ORDERS).includes(:amazon_account).map { |o| order_json(o) }
    }
  end

  def captures
    html = params.require(:html).to_s
    if html.bytesize > Amazon::CapturesController::MAX_HTML_BYTES
      return render json: { error: "Page too large" }, status: :content_too_large
    end

    account = family.amazon_accounts.find_or_create_by!(name: params.require(:account).to_s.strip.first(60))
    capture = account.ingest(url: params.require(:url).to_s, html: html)
    render json: capture_json(capture)
  end

  def reparse
    family.amazon_accounts.each(&:reparse_all!)
    head :no_content
  end

  def save_session
    account = family.amazon_accounts.find_or_create_by!(name: params.require(:account).to_s.strip.first(60))
    cookies = params.require(:cookies).map { |c| c.permit(:name, :value, :domain, :path, :expires_at).to_h }
    account.save_session!(cookies: cookies, user_agent: params[:user_agent])
    AmazonAutoSyncJob.perform_later(account)
    render json: account_json(account)
  rescue ArgumentError => e
    render json: { error: "unprocessable_entity", message: e.message }, status: :unprocessable_entity
  end

  # Runs in the background; the app polls GET /api/v1/amazon for the result.
  def sync
    accounts = family.amazon_accounts.select(&:auto_sync_enabled?)
    accounts.each do |account|
      next if account.auto_sync_checked_at && account.auto_sync_checked_at > SYNC_COOLDOWN.ago

      AmazonAutoSyncJob.perform_later(account)
    end
    render json: { accounts: accounts.map { |a| account_json(a) } }, status: :accepted
  end

  private
    def family
      current_resource_owner.family
    end

    def bucket_json(bucket, count)
      scope = "amazon.reconcile.buckets.#{bucket}"
      {
        key: bucket,
        count: count,
        label: t("#{scope}.short_label"),
        title: t("#{scope}.title"),
        description: t("#{scope}.description"),
        at_risk: AmazonAccount::Reconciliation::AT_RISK_BUCKETS.include?(bucket)
      }
    end

    def row_json(row)
      item = row.item || {}
      {
        bucket: row.bucket,
        amazon_account: row.amazon_account&.name,
        title: item[:title].presence || row.event&.merchant_label ||
          t("amazon.shared.order", number: row.order&.order_number || row.event&.order_number),
        image_url: item[:image_url],
        amount: row.amount&.to_f,
        note: helpers.amazon_row_note(row),
        status_detail: item[:status_detail].presence,
        order_number: row.order&.order_number || row.event&.order_number,
        refunded_on: row.event&.occurred_on,
        payment_method: row.event&.payment_method,
        ordered_on: row.order&.ordered_on,
        order_total: row.order&.total&.to_f
      }
    end

    def account_json(account)
      {
        id: account.id,
        name: account.name,
        last_synced_at: account.last_synced_at,
        auto_sync: {
          enabled: account.auto_sync_enabled?,
          status: account.auto_sync_status,
          checked_at: account.auto_sync_checked_at,
          error: account.auto_sync_error
        }
      }
    end

    def order_json(order)
      {
        order_number: order.order_number,
        amazon_account: order.amazon_account.name,
        ordered_on: order.ordered_on,
        total: order.total&.to_f,
        status: order.status,
        whole_foods: order.whole_foods,
        cancelled: order.cancelled,
        items: order.item_list.first(6).map { |i| { title: i[:title], image_url: i[:image_url], price: i[:price], status: i[:status] } }
      }
    end

    def capture_json(capture)
      {
        account: capture.amazon_account.name,
        kind: capture.kind,
        found: capture.records_found,
        new: capture.records_new,
        error: capture.parse_error,
        created_at: capture.created_at
      }
    end
end
