# An Amazon.com login whose orders, returns and refunds the family tracks.
# Data arrives as raw pages from the iPhone app's Amazon browser (see #ingest).
class AmazonAccount < ApplicationRecord
  include Encryptable

  DESKTOP_USER_AGENT = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.6 Safari/605.1.15".freeze
  AUTO_SYNC_STATUSES = %w[active signed_out blocked error].freeze

  encrypts :session_cookies if encryption_ready?

  belongs_to :family
  has_many :page_captures, class_name: "AmazonPageCapture", dependent: :destroy
  has_many :orders, class_name: "AmazonOrder", dependent: :destroy
  has_many :payment_events, class_name: "AmazonPaymentEvent", dependent: :destroy

  validates :name, presence: true
  validates :auto_sync_status, inclusion: { in: AUTO_SYNC_STATUSES }, allow_nil: true

  # Signed-out logins wait for fresh cookies from the app rather than retrying.
  scope :auto_syncable, -> { where.not(session_cookies: nil).where(auto_sync_status: [ nil, "active", "error", "blocked" ]) }

  # Stores a page, parses it and reports how many records were new, so the app's
  # "Sync" can stop paging once it reaches data it has already sent.
  def ingest(url:, html:)
    capture = page_captures.create!(url: url, html: html, kind: AmazonPageCapture.kind_for(url))
    capture.parse!
    touch(:last_synced_at)
    capture
  end

  # Cookies the app's Amazon browser holds for amazon.com, as
  # [{ name:, value:, domain:, path:, expires_at: }].
  def save_session!(cookies:, user_agent:)
    amazon_cookies = Array(cookies).map { |c| c.to_h.stringify_keys.slice("name", "value", "domain", "path", "expires_at") }
                                   .select { |c| c["name"].present? && c["domain"].to_s.match?(/(\A|\.)amazon\.com\z/) }
    raise ArgumentError, "No Amazon cookies" if amazon_cookies.empty?

    update!(session_cookies: amazon_cookies.to_json, session_user_agent: user_agent.to_s.first(300).presence,
            session_saved_at: Time.current, auto_sync_status: "active", auto_sync_error: nil)
  end

  def session_cookie_list
    session_cookies.present? ? JSON.parse(session_cookies) : []
  rescue JSON::ParserError
    []
  end

  def auto_sync_enabled?
    session_cookies.present?
  end

  def auto_sync!
    AutoSync.new(self).run!
  end

  def reparse_all!
    page_captures.order(:created_at).find_each(&:parse!)
  end
end
