# frozen_string_literal: true

require "spec_helper"
require "panko/code_gen"

RSpec.describe "Output Mode Sink contract" do
  describe "Generator.sink_for" do
    it "raises ArgumentError for an unknown mode - the one dispatch home" do
      expect {
        Panko::CodeGen::Generator.sink_for(:xml)
      }.to raise_error(ArgumentError, /unknown output mode/)
    end
  end
end
