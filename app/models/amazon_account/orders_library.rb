# Runs lib/amazon_orders/fetch.py, which uses the amazon-orders Python library
# (github.com/alexdlaird/amazon-orders) to read recent orders and payments with
# the session the app saved. The library is maintained against Amazon's pages,
# so it keeps working when Amazon changes them.
class AmazonAccount::OrdersLibrary
  PYTHON = ENV.fetch("AMAZON_ORDERS_PYTHON", "/opt/amazon-orders/bin/python")
  SCRIPT = Rails.root.join("lib/amazon_orders/fetch.py").to_s
  TIMEOUT = 180

  Result = Data.define(:status, :message, :orders, :transactions, :cookies)

  def self.available?
    File.executable?(PYTHON) && File.exist?(SCRIPT)
  end

  # cookies: [{ "name", "value", "domain", "path", "expires_at" }] as AmazonAccount stores them.
  def fetch(cookies:, days: 30, user_agent: nil)
    request = { cookies: cookies.map { |c| to_library_cookie(c) }, days: days, orders_filter: days > 30 ? "months-3" : "last30",
                user_agent: user_agent }.compact
    output = run(request.to_json)
    reply = JSON.parse(output)

    Result.new(
      status: reply["status"],
      message: reply["message"],
      orders: Array(reply["orders"]),
      transactions: Array(reply["transactions"]),
      cookies: reply.key?("cookies") ? Array(reply["cookies"]).map { |c| from_library_cookie(c) } : nil
    )
  rescue JSON::ParserError
    Result.new(status: "error", message: "amazon-orders gave no answer", orders: [], transactions: [], cookies: nil)
  end

  private
    def run(input)
      Open3.popen3(PYTHON, SCRIPT) do |stdin, stdout, stderr, wait|
        stdin.write(input)
        stdin.close
        err_reader = Thread.new { stderr.read }
        out_reader = Thread.new { stdout.read }

        unless wait.join(TIMEOUT)
          Process.kill("KILL", wait.pid)
          raise Timeout::Error, "amazon-orders took longer than #{TIMEOUT}s"
        end
        Rails.logger.info("amazon-orders: #{err_reader.value.to_s.last(500)}") if err_reader.value.present?
        out_reader.value
      end
    end

    def to_library_cookie(cookie)
      expires = cookie["expires_at"].present? ? (Time.zone.parse(cookie["expires_at"].to_s)&.to_i) : nil
      { name: cookie["name"], value: cookie["value"], domain: cookie["domain"], path: cookie["path"].presence || "/", secure: true, expires: expires }.compact
    end

    def from_library_cookie(cookie)
      expires = cookie["expires"].is_a?(Numeric) && cookie["expires"].positive? ? Time.zone.at(cookie["expires"]).iso8601 : nil
      { "name" => cookie["name"], "value" => cookie["value"], "domain" => cookie["domain"], "path" => cookie["path"] || "/", "expires_at" => expires }
    end
end
