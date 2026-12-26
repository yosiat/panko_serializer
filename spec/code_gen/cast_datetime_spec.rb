# frozen_string_literal: true

require "panko/code_gen"

# Hash mode must produce the same values that Oj's +:rails+ mode writes in JSON mode.
RSpec.describe "Panko::CodeGen.cast_datetime" do
  subject(:cast) { Panko::CodeGen.cast_datetime(value) }

  describe "datetime types" do
    context "when a UTC Time" do
      let(:value) { Time.utc(2026, 7, 6, 19, 26, 36, 590_000) }

      it "renders the same ISO-8601 String that #as_json (and Oj :rails) produce" do
        expect(cast).to eq(value.as_json)
      end
    end

    context "when a Date" do
      let(:value) { Date.new(2026, 7, 6) }

      it "renders the plain ISO date" do
        expect(cast).to eq(value.as_json)
      end
    end
  end

  describe "non-datetime values" do
    context "when a String" do
      let(:value) { "already a string" }

      it "passes the same String object through" do
        expect(cast).to equal(value)
      end
    end

    context "when a Symbol" do
      let(:value) { :status }

      it "stringifies the Symbol like #as_json" do
        expect(cast).to eq("status")
      end
    end

    context "when an object with its own as_json" do
      let(:value) do
        Class.new {
          def as_json(*)
            {"id" => 7}
          end
        }.new
      end

      it "flattens it through its as_json" do
        expect(cast).to eq("id" => 7)
      end
    end
  end
end
