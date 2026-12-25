# Continues the pattern of past vests until the unvested shares run out. Each
# amount that repeats is taken as one grant on its own quarterly (or other)
# rhythm. A guess to check against the grant agreement, not a schedule.
class StockVest::Projection
  LOOKBACK = 13.months
  MAX_VESTS = 40

  def initialize(family, symbol:, unvested:, today: Date.current)
    @family = family
    @symbol = symbol
    @unvested = unvested.to_d
    @today = today
  end

  # [ [ date, shares ], ... ] soonest first
  def rows
    streams = grants
    return [] if streams.empty?

    left = @unvested
    rows = []
    while left.positive? && rows.size < MAX_VESTS
      stream = streams.min_by { |s| s[:next] }
      shares = [ stream[:shares], left ].min
      rows << [ weekday(stream[:next]), shares ]
      left -= shares
      stream[:step] += 1
      stream[:next] = stream[:anchor] >> (stream[:months] * stream[:step])
    end
    rows
  end

  # Replaces what was projected before; typed vests stay and count toward the total.
  def save!
    StockVest.transaction do
      @family.stock_vests.where(symbol: @symbol, source: "projected").delete_all
      typed = @family.stock_vests.upcoming(@today).where(symbol: @symbol).to_a
      @unvested -= typed.sum(&:shares)
      rows.each { |date, shares| @family.stock_vests.create_or_find_by!(symbol: @symbol, vests_on: date, shares: shares) { |vest| vest.source = "projected" } }
    end
  end

  private
    def grants
      past = @family.stock_vests.where(symbol: @symbol, source: "detected", vests_on: (@today - LOOKBACK)..@today).order(:vests_on)
      past.group_by(&:shares).filter_map do |shares, vests|
        next if vests.size < 2

        gaps = vests.map(&:vests_on).each_cons(2).map { |a, b| ((b - a).to_i / 30.4).round }
        months = gaps.sort[gaps.size / 2]
        next unless months.positive?

        anchor = vests.last.vests_on
        step = 1
        step += 1 while (anchor >> (months * step)) <= @today
        { shares: shares, months: months, anchor: anchor, step: step, next: anchor >> (months * step) }
      end
    end

    def weekday(date)
      date += 1.day while date.on_weekend?
      date
    end
end
