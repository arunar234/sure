# An Amazon.com login whose orders, returns and refunds the family tracks.
# Data arrives as raw pages from the iPhone app's Amazon browser (see #ingest).
class AmazonAccount < ApplicationRecord
  belongs_to :family
  has_many :page_captures, class_name: "AmazonPageCapture", dependent: :destroy
  has_many :orders, class_name: "AmazonOrder", dependent: :destroy
  has_many :payment_events, class_name: "AmazonPaymentEvent", dependent: :destroy

  validates :name, presence: true

  # Stores a page, parses it and reports how many records were new, so the app's
  # "Sync" can stop paging once it reaches data it has already sent.
  def ingest(url:, html:)
    capture = page_captures.create!(url: url, html: html, kind: AmazonPageCapture.kind_for(url))
    capture.parse!
    touch(:last_synced_at)
    capture
  end

  def reparse_all!
    page_captures.order(:created_at).find_each(&:parse!)
  end
end
