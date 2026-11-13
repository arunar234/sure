module AmazonHelper
  BUCKET_TONES = {
    not_shipped: :warning, return_pending: :info, missing: :error, review: :warning,
    unlinked: :neutral, off_card: :neutral, pending: :info, confirmed: :success
  }.freeze

  # The Auditor iPhone app identifies itself in its user agent and opens its
  # native Amazon browser when a page links to auditor-app://amazon-sync.
  def auditor_app?
    request.user_agent.to_s.include?("AuditorApp")
  end

  def amazon_money(amount, currency = "USD")
    return t("amazon.shared.unknown_amount") if amount.nil?

    format_money(Money.new(amount, currency))
  end

  def amazon_bucket_tone(bucket)
    BUCKET_TONES.fetch(bucket, :neutral)
  end

  def amazon_status_tone(status)
    case status.to_s
    when /refund/i then :success
    when /return/i then :warning
    when /cancel/i then :neutral
    else :info
    end
  end

  def amazon_params(**overrides)
    params.permit(:tab, :bucket, :range, :filter, :account, :store_card).to_h.symbolize_keys.merge(overrides).compact_blank
  end

  # The line explaining a reconciliation row, worded for its bucket.
  def amazon_row_note(row)
    case row.bucket
    when :not_shipped
      row.amount ? t("amazon.reconcile.notes.not_shipped", amount: amazon_money(row.amount)) : t("amazon.reconcile.notes.not_shipped_unknown")
    when :confirmed, :review
      key = row.bucket == :confirmed ? "confirmed" : "review"
      t("amazon.reconcile.notes.#{key}", amount: amazon_money(row.credit.amount.abs, row.credit.currency),
        date: l(row.credit.date, format: :long), account: row.credit.account.name)
    when :unlinked
      t("amazon.reconcile.notes.unlinked", last4: row.event.card_last4)
    when :pending
      row.event&.pending? ? t("amazon.reconcile.notes.in_progress") : t("amazon.reconcile.notes.pending")
    else
      t("amazon.reconcile.notes.#{row.bucket}")
    end
  end
end
