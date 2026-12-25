require "csv"
require "zip"

# The year as a zip of spreadsheets, for a tax preparer or your own return.
class TaxYear::Export
  NOTE = <<~TEXT.freeze
    A worksheet from your connected accounts, not a tax form. Check it against
    your 1099s and W-2 before filing.

    sales.csv      A blank cost means the brokerage didn't share it; use the
                   1099-B. "vest" means the shares were sold the day they
                   vested, so their cost is that day's price. "average" is the
                   average cost, which may differ from the lots sold. Holding
                   periods and wash sales aren't worked out.
    vests.csv      Stock that vested. This is already in your W-2 wages.
    tagged.csv     Transactions with "tax" in one of their tags.
  TEXT

  def initialize(tax_year)
    @year = tax_year
  end

  def filename
    "auditor-taxes-#{@year.year}.zip"
  end

  def to_zip
    buffer = Zip::OutputStream.write_buffer do |zip|
      files.each do |name, body|
        zip.put_next_entry(name)
        zip.write(body)
      end
    end
    buffer.string
  end

  def files
    {
      "README.txt" => "Tax year #{@year.year}\nInvestment accounts: #{@year.included_accounts.map(&:name).join(", ")}\n\n#{NOTE}",
      "sales.csv" => csv(%w[date account symbol quantity proceeds cost cost_source gain], @year.sales.map { |s| [ s.date, s.account, s.symbol, s.quantity.to_s("F"), s.proceeds.to_s("F"), s.cost&.to_s("F"), s.cost_source, s.gain&.to_s("F") ] }),
      "dividends.csv" => items(@year.dividends),
      "interest.csv" => items(@year.interest),
      "tax_withheld.csv" => items(@year.withheld),
      "vests.csv" => csv(%w[date symbol shares price value tax_withheld], @year.vests.map { |v| [ v.vests_on, v.symbol, v.shares.to_s("F"), v.price&.to_s("F"), v.value&.round(2)&.to_s("F"), v.tax_withheld&.to_s("F") ] }),
      "spending.csv" => csv(%w[category spent], @year.spending.map { |name, total| [ name, total.to_d.round(2).to_s("F") ] }),
      "tagged.csv" => items(@year.tagged)
    }
  end

  private
    def items(rows)
      csv(%w[date account name amount], rows.map { |i| [ i.date, i.account, i.name, i.amount.to_s("F") ] })
    end

    def csv(headers, rows)
      CSV.generate do |out|
        out << headers
        rows.each { |row| out << row.map { |cell| safe(cell) } }
      end
    end

    # Bank text starting with = + - @ would run as a formula in a spreadsheet.
    def safe(cell)
      cell.is_a?(String) && cell.match?(/\A[=+\-@\t\r]/) && !cell.match?(/\A-?\d/) ? "'#{cell}" : cell
    end
end
