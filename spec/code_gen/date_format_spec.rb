# frozen_string_literal: true

require "spec_helper"
require "date"
require "panko/code_gen"

RSpec.describe Panko::CodeGen::DateFormat do
  subject(:formatted) { described_class.format_raw(raw) }

  describe "recognized DB date strings" do
    it "returns the same String object for a standard Gregorian date" do
      raw = +"2026-07-10"
      expect(described_class.format_raw(raw)).to equal(raw)
    end

    it "accepts the earliest supported Gregorian year (1583)" do
      raw = "1583-01-01"
      expect(described_class.format_raw(raw)).to equal(raw)
    end

    it "accepts 400-year leap dates (2000-02-29)" do
      raw = "2000-02-29"
      expect(described_class.format_raw(raw)).to equal(raw)
    end

    it "accepts 4-year leap dates (2024-02-29)" do
      raw = "2024-02-29"
      expect(described_class.format_raw(raw)).to equal(raw)
    end

    it "accepts month-end boundaries for 30-day and 31-day months" do
      %w[2026-01-31 2025-02-28 2026-04-30 2026-07-31 2026-11-30 2026-12-31].each do |date_str|
        expect(described_class.format_raw(date_str)).to equal(date_str)
      end
    end
  end

  describe "unrecognized or out-of-range values fall back to nil" do
    [
      ["100-year non-leap Feb 29", "1900-02-29"],
      ["non-leap Feb 29", "2025-02-29"],
      ["April 31", "2026-04-31"],
      ["June 31", "2026-06-31"],
      ["month 00", "2026-00-10"],
      ["month 13", "2026-13-10"],
      ["day 00", "2026-07-00"],
      ["day 32", "2026-07-32"],
      ["pre-1583 Gregorian reform date", "1582-10-05"],
      ["pre-1583 Julian date", "1582-10-04"],
      ["three-digit year", "0999-01-01"],
      ["slash-delimited date", "2026/07/10"],
      ["non-digit byte in day", "2026-07-1a"],
      ["non-digit byte in year", "202a-07-10"],
      ["missing leading zero (non-10-byte)", "2026-7-10"],
      ["datetime string (>10 bytes)", "2026-07-10 00:00:00"],
      ["empty string", ""],
      ["non-UTF-8 ASCII-8BIT string", "2026-07-10".b],
      ["Date object (dirty attribute)", Date.new(2026, 7, 10)],
      ["nil", nil],
      ["integer", 20_260_710]
    ].each do |label, input|
      it "returns nil for #{label}" do
        expect(described_class.format_raw(input)).to be_nil
      end
    end
  end
end
