# Base for parsers that turn a captured Amazon page into records. Amazon's markup
# changes often, so parsers lean on visible text (dates, "Order #", amounts)
# rather than class names wherever they can.
class AmazonAccount::PageParser
  Result = Data.define(:found, :created)

  MONTHS = Date::MONTHNAMES.compact.join("|")
  DATE = /\A(?:#{MONTHS}) \d{1,2}, \d{4}\z/
  ORDER_NUMBER = /\b(\d{3}-\d{7}-\d{7}|D\d{2}-\d{7}-\d{7})\b/
  MONEY = /([+-])?\s*\$\s?([\d,]+\.\d{2})/

  attr_reader :amazon_account, :doc

  def initialize(amazon_account, html)
    @amazon_account = amazon_account
    @doc = Nokogiri::HTML(html)
    @doc.css("script, style, noscript, template").remove
  end

  private
    # Visible text of `node`, one entry per text node, whitespace collapsed.
    def lines_of(node = doc.at("body") || doc)
      node.xpath(".//text()").map { |t| t.text.gsub(/[[:space:]]+/, " ").strip }.reject(&:blank?)
    end

    def parse_date(text)
      Date.strptime(text.strip, "%B %d, %Y")
    rescue Date::Error, ArgumentError
      nil
    end

    def parse_money(text)
      m = text.to_s.match(MONEY) or return nil
      amount = m[2].delete(",").to_d
      m[1] == "-" ? -amount : amount
    end
end
