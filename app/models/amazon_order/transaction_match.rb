# The Amazon or Whole Foods order behind a card charge. Amazon charges per
# shipment, so the link is through Your Payments, which has the exact amount
# charged and the order it was for, not through the order's total.
class AmazonOrder::TransactionMatch
  MERCHANT = /amazon|amzn|whole\s?foods|wholefds|\bwfm\b/i
  # Cards post a charge up to a few days after Amazon makes it.
  WINDOW_BEFORE = 6.days
  WINDOW_AFTER = 2.days

  def self.for(transaction)
    new(transaction).order
  end

  def initialize(transaction)
    @transaction = transaction
    @entry = transaction.entry
  end

  def order
    return nil unless @entry.name.match?(MERCHANT) || @transaction.merchant&.name.to_s.match?(MERCHANT)

    payment = closest_payment or return nil
    orders.find_by(order_number: payment.order_number) || whole_foods_order(payment)
  end

  private
    def family
      @family ||= @entry.account.family
    end

    def orders
      AmazonOrder.where(amazon_account: family.amazon_accounts)
    end

    def closest_payment
      payments = AmazonPaymentEvent.where(amazon_account: family.amazon_accounts, kind: @entry.amount.negative? ? "refund" : "charge", amount: @entry.amount.abs,
                                          occurred_on: (@entry.date - WINDOW_BEFORE)..(@entry.date + WINDOW_AFTER)).reject(&:off_card?)
      mask = @entry.account.account_providers.filter_map { |ap| ap.provider.try(:mask) }.first
      payments = payments.select { |payment| payment.card_last4.blank? || payment.card_last4 == mask } if mask
      payments.min_by { |payment| (payment.occurred_on - @entry.date).abs }
    end

    # A Whole Foods payment carries a store receipt id instead of the order
    # number, so match the receipt by its total and day.
    def whole_foods_order(payment)
      return nil unless payment.merchant_label.to_s.match?(/whole\s?foods/i)

      orders.where(whole_foods: true, total: payment.amount, ordered_on: (payment.occurred_on - 3.days)..(payment.occurred_on + 1.day)).order(ordered_on: :desc).first
    end
end
