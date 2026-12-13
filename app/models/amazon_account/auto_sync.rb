# Fetches an Amazon account's recent orders and payments on the server with the
# cookies the iPhone app saved after its last sync, so new orders, Whole Foods
# receipts and refunds arrive without opening the app.
#
# The amazon-orders library does the reading where it's installed (the Docker
# image); otherwise the pages are fetched here and read by the page parsers.
# Amazon signs the session out now and then; the account is then marked
# "signed_out" and stays so until the app sends fresh cookies.
class AmazonAccount::AutoSync
  PAGES = [
    "https://www.amazon.com/cpe/yourpayments/transactions",
    "https://www.amazon.com/your-orders/orders"
  ].freeze
  MAX_REDIRECTS = 5
  TIMEOUT = 20

  Response = Data.define(:url, :status, :body)

  class SignedOut < StandardError; end
  class Blocked < StandardError; end

  attr_reader :account

  def initialize(account)
    @account = account
    @jar = Array(account.session_cookie_list).map(&:symbolize_keys)
  end

  def run!
    return run_library! if AmazonAccount::OrdersLibrary.available?

    added = 0
    PAGES.each do |url|
      response = fetch(url)
      raise SignedOut if signed_out?(response)
      raise Blocked if blocked?(response)

      added += ingest(response)
    end

    account.update!(session_cookies: @jar.to_json, auto_sync_status: "active", auto_sync_error: nil,
                    auto_sync_checked_at: Time.current, last_synced_at: Time.current)
    added
  rescue SignedOut
    account.update!(auto_sync_status: "signed_out", auto_sync_error: "Amazon signed this login out. Open Amazon in the app to sign in again.",
                    auto_sync_checked_at: Time.current)
    0
  rescue Blocked
    account.update!(auto_sync_status: "blocked", auto_sync_error: "Amazon asked for a security check. Open Amazon in the app once.",
                    auto_sync_checked_at: Time.current)
    0
  rescue StandardError => e
    account.update!(auto_sync_status: "error", auto_sync_error: "#{e.class}: #{e.message}".truncate(250), auto_sync_checked_at: Time.current)
    0
  end

  # A first run reads three months so the app has history to show.
  def run_library!
    days = account.auto_sync_checked_at.nil? ? 90 : 30
    result = AmazonAccount::OrdersLibrary.new.fetch(cookies: @jar.map(&:stringify_keys), days: days,
                                                    user_agent: account.session_user_agent)
    cookies = result.cookies.presence&.to_json || account.session_cookies

    case result.status
    when "ok"
      added = AmazonAccount::LibraryImport.new(account).import!(orders: result.orders, transactions: result.transactions)
      account.update!(session_cookies: cookies, auto_sync_status: "active", auto_sync_error: nil,
                      auto_sync_checked_at: Time.current, last_synced_at: Time.current)
      added
    when "signed_out"
      account.update!(auto_sync_status: "signed_out", auto_sync_checked_at: Time.current,
                      auto_sync_error: "Amazon signed this login out. Open Amazon in the app to sign in again.")
      0
    when "blocked"
      account.update!(auto_sync_status: "blocked", auto_sync_checked_at: Time.current,
                      auto_sync_error: "Amazon asked for a security check. Open Amazon in the app once.")
      0
    else
      account.update!(session_cookies: cookies, auto_sync_status: "error", auto_sync_checked_at: Time.current,
                      auto_sync_error: result.message.to_s.truncate(250).presence || "amazon-orders failed")
      0
    end
  rescue StandardError => e
    account.update!(auto_sync_status: "error", auto_sync_error: "#{e.class}: #{e.message}".truncate(250), auto_sync_checked_at: Time.current)
    0
  end

  private
    # Keeps a fetched page only when it brought something new, or when it read
    # nothing at all (likely a layout change worth looking at); unchanged pages
    # would otherwise add a megabyte every run.
    def ingest(response)
      capture = account.page_captures.create!(url: response.url, html: response.body, kind: AmazonPageCapture.kind_for(response.url))
      capture.parse!

      if capture.records_found.zero?
        account.page_captures.where(kind: capture.kind, records_found: 0).where.not(id: capture.id).delete_all
      elsif capture.records_new.zero?
        capture.destroy!
      end
      capture.records_new
    end

    def fetch(url, redirects = 0)
      uri = URI.parse(url)
      request = Net::HTTP::Get.new(uri)
      request["User-Agent"] = account.session_user_agent.presence || AmazonAccount::DESKTOP_USER_AGENT
      request["Accept"] = "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8"
      request["Accept-Language"] = "en-US,en;q=0.9"
      request["Cookie"] = cookie_header_for(uri)

      response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: TIMEOUT, read_timeout: TIMEOUT) do |http|
        http.request(request)
      end
      Array(response.get_fields("set-cookie")).each { |header| store_cookie(header, uri) }

      if response.is_a?(Net::HTTPRedirection) && redirects < MAX_REDIRECTS
        return fetch(URI.join(url, response["location"]).to_s, redirects + 1)
      end

      Response.new(url: url, status: response.code.to_i, body: response.body.to_s.dup.force_encoding("UTF-8").scrub)
    end

    def signed_out?(response)
      response.url.include?("/ap/signin") || response.body.include?('id="ap_email"') ||
        response.body.include?('name="signIn"') || response.status == 401
    end

    def blocked?(response)
      response.body.include?("/errors/validateCaptcha") || response.status == 503
    end

    def cookie_header_for(uri)
      now = Time.current
      @jar.select { |c| domain_match?(c[:domain], uri.host) && (c[:expires_at].blank? || Time.zone.parse(c[:expires_at].to_s) > now) }
          .map { |c| "#{c[:name]}=#{c[:value]}" }
          .join("; ")
    end

    def domain_match?(domain, host)
      d = domain.to_s.delete_prefix(".")
      host == d || host.end_with?(".#{d}")
    end

    def store_cookie(header, uri)
      pair, *attributes = header.split(";").map(&:strip)
      name, value = pair.to_s.split("=", 2)
      return if name.blank?

      attrs = attributes.to_h { |a| k, v = a.split("=", 2); [ k.downcase, v ] }
      domain = attrs["domain"].presence || uri.host
      expires_at = if attrs["max-age"]
        Time.current + attrs["max-age"].to_i
      elsif attrs["expires"]
        Time.zone.parse(attrs["expires"]) rescue nil
      end

      @jar.reject! { |c| c[:name] == name && c[:domain].to_s.delete_prefix(".") == domain.delete_prefix(".") }
      return if value.blank? || value == "-" || (expires_at && expires_at < Time.current)

      @jar << { name: name, value: value, domain: domain, path: attrs["path"] || "/", expires_at: expires_at&.iso8601 }
    end
end
