# Money that has been coming in or going out of a cash account on a steady
# beat for about the same amount, such as a paycheck or a phone bill.
class CashForecast::Pattern
  LOOKBACK = 210
  MIN_TIMES = 3

  # The days between two, and how far off the beat one may land.
  BEATS = { 6..8 => 2, 13..16 => 3, 27..35 => 6 }.freeze
  MONTHLY = 27..35

  # Within this share of the usual amount counts as "about the same".
  AMOUNT_BAND = 0.35
  # Past due by more than this, it has stopped.
  GRACE = 5

  # One payday or bill can arrive as several transactions over a few days.
  Occasion = Data.define(:date, :amount, :entry)

  def self.find_in(accounts, today:)
    entries = Entry.where(account_id: accounts.map(&:id), entryable_type: "Transaction", excluded: false, date: (today - LOOKBACK)..today)
                   .excluding_pending.includes(entryable: [ :merchant, :transfer_as_inflow, :transfer_as_outflow ])
                   .reject { |entry| entry.entryable.transfer || Transaction::UNCATEGORIZED_EXCLUDED_KINDS.include?(entry.entryable.kind) || entry.amount.zero? }

    entries.group_by { |entry| [ key_for(entry.name), entry.amount.negative?, entry.currency ] }
           .reject { |(key, _, _), _| key.blank? }
           .map { |(key, _, _), group| new(key, group) }
           .select { |pattern| pattern.steady? && pattern.next_date >= today - GRACE }
  end

  # Banks tack dates, ids and shortened words onto the end, so the first words
  # are what two of the same share. Four, because an employer's payroll and its
  # other payments can match for three ("Amazon.com Svcs", "Amazon.com Servi").
  def self.key_for(name)
    name.to_s.downcase.gsub(/[^a-z&]+/, " ").split.first(4).join(" ")
  end

  attr_reader :key

  def initialize(key, entries)
    @key = key
    @occasions = entries.sort_by(&:date).slice_when { |a, b| (b.date - a.date).to_i > 3 }
                        .map { |days| Occasion.new(date: days.last.date, amount: days.sum(&:amount), entry: days.max_by { |entry| entry.amount.abs }) }
  end

  def steady?
    occasions.size >= MIN_TIMES && beat.present? && gaps.last(5).all? { |gap| (gap - every).abs <= beat } && usual.size >= 2
  end

  # Signed like an entry: positive is money out.
  def amount
    usual.last.amount
  end

  def direction
    amount.negative? ? "in" : "out"
  end

  def name
    latest.entry.entryable.merchant&.name.presence || latest.entry.name.split(/ - |\s{2,}|\(/).first.to_s.strip.truncate(40)
  end

  def currency = latest.entry.currency
  def account_id = latest.entry.account_id
  def logo_url = latest.entry.entryable.merchant.try(:logo_url)
  def seen = occasions.size
  def last_date = latest.date

  def next_date
    date_after(1)
  end

  def dates(from, to)
    (1..).lazy.map { |step| date_after(step) }.take_while { |date| date <= to }.filter_map { |date| date < from ? (from if date >= from - GRACE) : date }.to_a.uniq
  end

  private
    attr_reader :occasions

    def latest
      occasions.last
    end

    def gaps
      @gaps ||= occasions.each_cons(2).map { |a, b| (b.date - a.date).to_i }
    end

    def every
      @every ||= gaps.sort[gaps.size / 2]
    end

    def beat
      BEATS.find { |days, _| days.cover?(every) }&.last
    end

    # Of the last three, the ones for about the same amount.
    def usual
      @usual ||= begin
        recent = occasions.last(3)
        middle = recent.map(&:amount).sort[recent.size / 2]
        recent.select { |occasion| (occasion.amount - middle).abs <= middle.abs * AMOUNT_BAND }
      end
    end

    def date_after(steps)
      MONTHLY.cover?(every) ? last_date.next_month(steps) : last_date + (every * steps)
    end
end
