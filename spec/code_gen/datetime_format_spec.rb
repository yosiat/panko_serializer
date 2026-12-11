# frozen_string_literal: true

require "spec_helper"
require "panko/code_gen"

RSpec.describe Panko::CodeGen::DateTimeFormat do
  subject(:formatted) { described_class.format_raw(raw) }

  describe "recognized DB datetime strings" do
    context "without fractional seconds" do
      let(:raw) { "2026-07-10 12:34:56" }

      it "splices the ISO-8601 shape with .000 milliseconds and Z" do
        expect(formatted).to eq("2026-07-10T12:34:56.000Z")
      end

      it "matches the type-cast #as_json rendering" do
        expect(formatted).to eq(Time.utc(2026, 7, 10, 12, 34, 56).as_json)
      end
    end

    context "with millisecond precision" do
      let(:raw) { "2026-07-10 12:34:56.789" }

      it "keeps the three fraction digits" do
        expect(formatted).to eq("2026-07-10T12:34:56.789Z")
      end
    end

    context "with microsecond precision" do
      let(:raw) { "2026-07-10 12:34:56.789123" }

      it "truncates (never rounds) to milliseconds, matching #xmlschema(3)" do
        expect(formatted).to eq("2026-07-10T12:34:56.789Z")
        expect(formatted).to eq(Time.utc(2026, 7, 10, 12, 34, 56, 789_123).as_json)
      end
    end

    context "with a single fraction digit" do
      let(:raw) { "2026-07-10 12:34:56.5" }

      it "zero-pads to milliseconds" do
        expect(formatted).to eq("2026-07-10T12:34:56.500Z")
      end
    end

    context "with a Postgres UTC offset suffix after a trimmed fraction" do
      # PG (session time zone UTC) trims trailing fraction zeros and appends "+00", so the digit
      # run ends before the raw string does.
      let(:raw) { "2026-07-10 12:34:56.5+00" }

      it "copies only the digit run and zero-pads to milliseconds" do
        expect(formatted).to eq("2026-07-10T12:34:56.500Z")
      end
    end

    context "with a Postgres UTC offset suffix after full microseconds" do
      let(:raw) { "2026-07-10 12:34:56.789123+00" }

      it "still truncates to milliseconds" do
        expect(formatted).to eq("2026-07-10T12:34:56.789Z")
      end
    end

    context "with a Postgres UTC offset suffix and no fraction" do
      let(:raw) { "2026-07-10 12:34:56+00" }

      it "splices .000 milliseconds" do
        expect(formatted).to eq("2026-07-10T12:34:56.000Z")
      end
    end

    context "when already ISO-8601 UTC" do
      let(:raw) { "2026-07-10T12:34:56.789Z" }

      it "passes the same String through" do
        expect(formatted).to equal(raw)
      end
    end
  end

  describe "unrecognized values fall back to nil" do
    context "when nil" do
      let(:raw) { nil }

      it { is_expected.to be_nil }
    end

    context "when a Time (dirty attribute holding the cast value)" do
      let(:raw) { Time.utc(2026, 7, 10, 12, 34, 56) }

      it { is_expected.to be_nil }
    end

    context "when a date-only string" do
      let(:raw) { "2026-07-10" }

      it { is_expected.to be_nil }
    end

    context "when a 19+ byte string without the datetime shape" do
      let(:raw) { "certainly not a datetime value" }

      it { is_expected.to be_nil }
    end
  end

  describe ".scratch_buffer" do
    it "returns the same mutable buffer on repeated calls in the same fiber" do
      buf1 = described_class.scratch_buffer
      buf2 = described_class.scratch_buffer

      expect(buf1).to be_a(String)
      expect(buf1.frozen?).to be(false)
      expect(buf2).to equal(buf1)
    end

    it "isolates buffers across fibers" do
      outer = described_class.scratch_buffer
      inner = Fiber.new { described_class.scratch_buffer }.resume

      expect(inner).not_to equal(outer)
    end
  end

  describe ".format_raw_into" do
    it "writes into the supplied buffer and returns that same String" do
      buf = described_class::TEMPLATE.dup
      result = described_class.format_raw_into("2026-07-10 12:34:56.789", buf)

      expect(result).to equal(buf)
      expect(result).to eq("2026-07-10T12:34:56.789Z")
    end

    it "allocates a fresh String when buf is nil" do
      result = described_class.format_raw_into("2026-07-10 12:34:56.789", nil)

      expect(result).to eq("2026-07-10T12:34:56.789Z")
    end

    it "never leaks trailing fraction digits across sequential reuse of the same buffer" do
      buf = described_class::TEMPLATE.dup
      iso = "2026-07-10T12:34:56.999Z"

      sequence = [
        ["2026-07-10 12:34:56.789", "2026-07-10T12:34:56.789Z"],
        ["2026-07-10 12:34:56.5", "2026-07-10T12:34:56.500Z"],
        ["2026-07-10 12:34:56", "2026-07-10T12:34:56.000Z"],
        ["2026-07-10 12:34:56.123456", "2026-07-10T12:34:56.123Z"],
        ["2026-07-10 12:34:56+00", "2026-07-10T12:34:56.000Z"],
        ["2026-07-10 12:34:56.45+00", "2026-07-10T12:34:56.450Z"],
        [iso, iso],
        [nil, nil],
        ["2026-07-10 01:02:03", "2026-07-10T01:02:03.000Z"]
      ]

      sequence.each do |input, expected|
        result = described_class.format_raw_into(input, buf)
        if expected.nil?
          expect(result).to be_nil
        elsif input.equal?(iso)
          expect(result).to equal(iso)
        else
          expect(result).to equal(buf)
          expect(result).to eq(expected)
        end
      end
    end
  end
end
