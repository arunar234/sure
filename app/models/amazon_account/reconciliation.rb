# Sorts every Amazon return and refund into a bucket by checking what Amazon says
# against the card credits that actually posted:
#
#   not_shipped    return started, item not sent back yet: money at risk until it is
#   return_pending sent back (or refunded per the order page), refund not in Your Payments yet
#   pending        refund issued recently, or still "In Progress"; card credits take days
#   missing        refund issued long enough ago, no matching card credit
#   review         a credit of a different amount (or ambiguous) is the closest match
#   unlinked       refunded to a card that isn't linked here, so it can't be checked
#   off_card       refunded to the Amazon gift card balance
#   confirmed      a card credit of the same amount posted in the expected window
class AmazonAccount::Reconciliation
  BUCKETS = %i[not_shipped return_pending missing review unlinked off_card pending confirmed].freeze
  AT_RISK_BUCKETS = %i[missing review].freeze
  WINDOW_BEFORE = 3.days
  WINDOW_AFTER = 12.days
  GRACE = 10.days

  Row = Data.define(:bucket, :amazon_account, :order, :item, :event, :amount, :credit)

  attr_reader :family, :include_store_card

  def initialize(family, include_store_card: true, today: Date.current)
    @family = family
    @include_store_card = include_store_card
    @today = today
  end

  def rows
    @rows ||= (refund_rows + return_rows).sort_by { |r| -(r.event&.occurred_on || r.order&.ordered_on || @today).jd }
  end

  def rows_in(bucket)
    rows.select { |r| r.bucket == bucket }
  end

  def counts
    BUCKETS.index_with { |b| rows_in(b).size }
  end

  def money_at_risk
    rows.select { |r| AT_RISK_BUCKETS.include?(r.bucket) }.sum { |r| r.amount.to_d }
  end

  def not_shipped_total
    rows_in(:not_shipped).sum { |r| r.amount.to_d }
  end

  private
    def amazon_accounts
      @amazon_accounts ||= family.amazon_accounts.to_a
    end

    def orders_by_number
      @orders_by_number ||= AmazonOrder.where(amazon_account: amazon_accounts).index_by(&:order_number)
    end

    def refund_events
      events = AmazonPaymentEvent.refunds.where(amazon_account: amazon_accounts).includes(:amazon_account).order(:occurred_on)
      include_store_card ? events : events.reject(&:store_card?)
    end

    def refund_rows
      used = Set.new
      refund_events.map do |event|
        order = orders_by_number[event.order_number]
        bucket, credit = classify(event, used)
        Row.new(bucket:, amazon_account: event.amazon_account, order:, item: order&.item_list&.first,
                event:, amount: event.amount, credit:)
      end
    end

    def classify(event, used)
      return [ :off_card, nil ] if event.gift_card?
      return [ :pending, nil ] if event.pending?

      accounts = accounts_for_card(event.card_last4)
      return [ :unlinked, nil ] if event.card_last4.present? && accounts.empty? && !amazon_named_credit?(event, used)

      candidates = credits_near(event.occurred_on).reject { |e| used.include?(e.id) }
      candidates = if accounts.any?
        candidates.select { |e| accounts.include?(e.account_id) }
      else
        candidates.select { |e| e.name.match?(/amazon|amzn/i) }
      end

      exact = candidates.find { |e| (e.amount.abs - event.amount).abs <= 0.01 }
      close = candidates.find { |e| (e.amount.abs - event.amount).abs <= [ 1, event.amount * 0.1 ].max }

      if exact
        used << exact.id
        [ :confirmed, exact ]
      elsif close
        used << close.id
        [ :review, close ]
      elsif @today - event.occurred_on < GRACE.in_days
        [ :pending, nil ]
      else
        [ :missing, nil ]
      end
    end

    # A card can be unlinked yet its refund still show up on a linked account with an
    # Amazon-named credit (e.g. a replaced card number). Only then is it checkable.
    def amazon_named_credit?(event, used)
      credits_near(event.occurred_on).any? do |e|
        !used.include?(e.id) && e.name.match?(/amazon|amzn/i) && (e.amount.abs - event.amount).abs <= 0.01
      end
    end

    # Returns started or in flight that Amazon hasn't refunded through Your Payments yet.
    def return_rows
      refunded_orders = refund_events.map(&:order_number).compact.to_set
      orders_by_number.values.flat_map do |order|
        next [] if refunded_orders.include?(order.order_number)

        order.item_list.filter_map do |item|
          bucket = return_bucket(item[:status], item[:status_detail])
          next unless bucket

          amount = order.item_list.size == 1 ? order.total : nil
          Row.new(bucket:, amazon_account: order.amazon_account, order:, item:, event: nil, amount:, credit: nil)
        end
      end
    end

    def return_bucket(status, detail)
      text = "#{status} #{detail}"
      return nil unless AmazonOrder.return_status?(status)
      return :not_shipped if text.match?(/when we receive your item|return started|drop off|ship (it|your item) back/i) &&
                             !text.match?(/in transit|received|refund has been issued|refunded/i)

      :return_pending
    end

    def credits_near(date)
      @credits ||= Entry.joins(:account)
                        .where(accounts: { family_id: family.id }, entryable_type: "Transaction")
                        .where("entries.amount < 0")
                        .where(date: earliest_refund_date..)
                        .to_a
      @credits.select { |e| e.date.between?(date - WINDOW_BEFORE, date + WINDOW_AFTER) }
    end

    def earliest_refund_date
      (refund_events.map(&:occurred_on).min || @today) - WINDOW_BEFORE
    end

    def accounts_for_card(last4)
      return [] if last4.blank?

      masks_by_account.select { |_, mask| mask == last4 }.keys
    end

    def masks_by_account
      @masks_by_account ||= begin
        account_ids = family.accounts.select(:id)
        via_providers = AccountProvider.where(account_id: account_ids, provider_type: "PlaidAccount")
                                       .joins("JOIN plaid_accounts ON plaid_accounts.id = account_providers.provider_id")
                                       .pluck("account_providers.account_id", "plaid_accounts.mask")
        legacy = Account.where(id: account_ids).joins(:plaid_account).pluck("accounts.id", "plaid_accounts.mask")
        (legacy + via_providers).to_h.compact
      end
    end
end
