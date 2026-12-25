# frozen_string_literal: true

json.partial! "api/v1/transactions/transaction", transaction: @transaction

# Only on a single transaction: both need queries of their own
json.attachments @transaction.attachments.sort_by(&:created_at).map { |attachment| Api::V1::TransactionAttachmentsController.json_for(attachment) }
if (order = AmazonOrder::TransactionMatch.for(@transaction))
  json.amazon_order do
    json.order_number order.order_number
    json.ordered_on order.ordered_on
    json.total order.total&.to_f
    json.whole_foods order.whole_foods
    json.items order.item_list do |item|
      json.title item[:title]
      json.image_url item[:image_url]
      json.price item[:price]
      json.status item[:status]
    end
  end
else
  json.amazon_order nil
end
