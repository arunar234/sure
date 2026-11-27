# frozen_string_literal: true

# Amazon refund reconciliation for the native mobile app.
#
#   GET  /api/v1/amazon           reconciliation summary + rows, Amazon accounts, sync log
#   POST /api/v1/amazon/captures  a page captured by the app's Amazon browser
#   POST /api/v1/amazon/reparse   re-read every stored page (after parser fixes)
class Api::V1::AmazonController < Api::V1::BaseController
  include ActionView::Helpers::DateHelper

  before_action -> { authorize_scope!(:read) }, only: :show
  before_action -> { authorize_scope!(:write) }, only: [ :captures, :reparse ]
  before_action :reject_guest_writes!, only: [ :captures, :reparse ]

  def show
    accounts = family.amazon_accounts.order(:name).to_a
    rec = AmazonAccount::Reconciliation.new(family, include_store_card: params[:store_card] != "0")
    captures = AmazonPageCapture.where(amazon_account: accounts).order(created_at: :desc).limit(25).includes(:amazon_account)

    render json: {
      accounts: accounts.map { |a| { id: a.id, name: a.name, last_synced_at: a.last_synced_at } },
      include_store_card: rec.include_store_card,
      currency: "USD",
      money_at_risk: rec.money_at_risk.to_f,
      not_shipped_total: rec.not_shipped_total.to_f,
      buckets: AmazonAccount::Reconciliation::BUCKETS.map { |b| bucket_json(b, rec.counts[b]) },
      rows: rec.rows.map { |row| row_json(row) },
      recent_captures: captures.map { |c| capture_json(c) }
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
