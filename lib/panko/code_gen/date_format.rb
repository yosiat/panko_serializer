# frozen_string_literal: true

module Panko::CodeGen
  # Validates a raw DB date String ("YYYY-MM-DD") and returns it unchanged without
  # building a Date. Used only when +ActiveSupport::JSON::Encoding.use_standard_json_time_format+
  # is true, matching +Date#as_json+.
  module DateFormat
    DAYS_IN_MONTH = [0, 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31].freeze

    module_function

    # Returns +nil+ when +raw+ is not a valid Gregorian "YYYY-MM-DD" UTF-8 String
    # (dirty Date, nil, non-UTF-8, pre-1583, or out-of-range); callers then use
    # the type-cast read.
    def format_raw(raw)
      return nil unless raw.is_a?(String) && raw.bytesize == 10 && raw.encoding == Encoding::UTF_8
      return nil unless raw.getbyte(4) == 45 && raw.getbyte(7) == 45

      y0 = raw.getbyte(0) - 48
      y1 = raw.getbyte(1) - 48
      y2 = raw.getbyte(2) - 48
      y3 = raw.getbyte(3) - 48
      m0 = raw.getbyte(5) - 48
      m1 = raw.getbyte(6) - 48
      d0 = raw.getbyte(8) - 48
      d1 = raw.getbyte(9) - 48

      return nil if y0 < 0 || y0 > 9 || y1 < 0 || y1 > 9 || y2 < 0 || y2 > 9 || y3 < 0 || y3 > 9
      return nil if m0 < 0 || m0 > 9 || m1 < 0 || m1 > 9 || d0 < 0 || d0 > 9 || d1 < 0 || d1 > 9

      year = y0 * 1000 + y1 * 100 + y2 * 10 + y3
      # Avoids Ruby's Date::ITALY 1582 Gregorian reform gap (Oct 5..14).
      return nil if year < 1583

      month = m0 * 10 + m1
      return nil if month < 1 || month > 12

      day = d0 * 10 + d1
      max_day = DAYS_IN_MONTH[month]
      max_day = 29 if month == 2 && year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
      return nil if day < 1 || day > max_day

      raw
    end
  end
end
