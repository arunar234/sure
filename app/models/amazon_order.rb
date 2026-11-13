class AmazonOrder < ApplicationRecord
  belongs_to :amazon_account

  scope :chronological, -> { order(ordered_on: :desc, order_number: :desc) }

  # Each item: { "title", "image_url", "price", "status", "status_detail" }.
  def item_list
    items.map { |item| item.with_indifferent_access }
  end

  def returns?
    item_list.any? { |item| AmazonOrder.return_status?(item[:status]) } || AmazonOrder.return_status?(status)
  end

  def self.return_status?(text)
    text.to_s.match?(/return|refund/i)
  end
end
