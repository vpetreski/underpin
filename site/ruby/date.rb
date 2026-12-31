# frozen_string_literal: true

# Ruby in the browser comes without its date library. The code on the page needs one thing of it: the Julian day
# number of a date. ruby_test.rb compares this with the real library for every day of the declared range.
class Date
  attr_reader :jd

  def self.iso8601(text)
    year, month, day = text.match(/\A(\d{4})-(\d{2})-(\d{2})\z/)&.captures&.map(&:to_i)
    raise ArgumentError, "invalid date" unless year

    new(year, month, day).tap { |date| raise ArgumentError, "invalid date" unless date.iso8601 == text }
  end

  def self.jd(number) = allocate.tap { |date| date.instance_variable_set(:@jd, number) }

  # Months are counted from March, so that the leap day is the last day of a year.
  def initialize(year, month, day)
    late = (14 - month) / 12
    years = year + 4800 - late
    months = month + (12 * late) - 3
    @jd = day + (((153 * months) + 2) / 5) + (365 * years) + (years / 4) - (years / 100) + (years / 400) - 32_045
  end

  def iso8601
    rest = jd + 32_044
    centuries = ((4 * rest) + 3) / 146_097
    rest -= 146_097 * centuries / 4
    years = ((4 * rest) + 3) / 1_461
    rest -= 1_461 * years / 4
    months = ((5 * rest) + 2) / 153
    day = rest - (((153 * months) + 2) / 5) + 1
    format("%04d-%02d-%02d", (100 * centuries) + years - 4800 + (months / 10), months + 3 - (12 * (months / 10)), day)
  end
end
