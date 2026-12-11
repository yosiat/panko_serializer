# frozen_string_literal: true

module Panko::CodeGen
  # Formats a raw DB datetime String ("YYYY-MM-DD HH:MM:SS[.fraction]") as ISO-8601 without
  # building a Time. Used only when +ActiveRecord.default_timezone+ is +:utc+, so the value is UTC.
  module DateTimeFormat
    TEMPLATE = "0000-00-00T00:00:00.000Z"
    SCRATCH_KEY = :_panko_dt_buf

    module_function

    # Fiber-local reusable buffer for JSON serialization, where Oj copies bytes into its
    # writer synchronously before the next attribute runs.
    def scratch_buffer
      Thread.current[SCRATCH_KEY] ||= TEMPLATE.dup
    end

    # Returns +nil+ when +raw+ is not a DB datetime String (a dirty attribute holding
    # a Time, a nil column, another adapter format); callers then use the type-cast read.
    def format_raw(raw)
      format_raw_into(raw, nil)
    end

    def format_raw_into(raw, buf)
      return nil unless raw.is_a?(String)
      len = raw.bytesize
      # Some adapters already return ISO-8601 UTC ("...T...Z").
      return raw if len >= 20 && raw.getbyte(len - 1) == 90 && raw.getbyte(10) == 84
      return nil if len < 19 || raw.getbyte(10) != 32

      out = buf || TEMPLATE.dup
      if len >= 23 && raw.getbyte(19) == 46
        b0 = raw.getbyte(20)
        b1 = raw.getbyte(21)
        b2 = raw.getbyte(22)
        if b0.between?(48, 57) && b1.between?(48, 57) && b2.between?(48, 57)
          out.bytesplice(0, 23, raw, 0, 23)
          out.setbyte(10, 84)
          return out
        end
      end

      out.bytesplice(0, 19, raw, 0, 19)
      out.setbyte(10, 84)
      # Reset all three fraction bytes so reused scratch buffers never leak trailing digits.
      b0 = b1 = b2 = 48
      if len > 20 && raw.getbyte(19) == 46
        # Truncate (never round) to milliseconds, like +#xmlschema(3)+. Copy only the
        # digits: PG trims trailing zeros and appends "+00" ("...15.5+00").
        d0 = raw.getbyte(20)
        if d0.between?(48, 57)
          b0 = d0
          d1 = raw.getbyte(21)
          if d1&.between?(48, 57)
            b1 = d1
            d2 = raw.getbyte(22)
            b2 = d2 if d2&.between?(48, 57)
          end
        end
      end
      out.setbyte(20, b0)
      out.setbyte(21, b1)
      out.setbyte(22, b2)
      out
    end
  end
end
