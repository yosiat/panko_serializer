# frozen_string_literal: true

require "panko/code_gen"

RSpec.describe Panko::CodeGen::Config do
  describe ".new with a single override" do
    it "overrides only supports_root_key, leaving the rest at their defaults" do
      config = described_class.new(supports_root_key: true)

      expect(config.supports_root_key).to be(true)
      expect(config.null_for_missing_has_one).to be(true)
      expect(config.hash_record_key_type).to eq(:string)
      expect(config.hash_output_key_type).to eq(:string)
    end
  end

  describe "structural validation at .new" do
    it "raises ArgumentError when omit_nil_attributes is not a Boolean" do
      expect {
        described_class.new(omit_nil_attributes: nil)
      }.to raise_error(ArgumentError, "Config#omit_nil_attributes: invalid value nil; must be true or false.")
    end
  end

  describe "error message format" do
    it "names the offending field and the observed value for hash_record_key_type" do
      expect {
        described_class.new(hash_record_key_type: :foo)
      }.to raise_error(
        Panko::CodeGen::DescriptorError,
        "Config#hash_record_key_type: invalid value :foo; must be :string or :symbol."
      )
    end

    it "names the offending field and the observed value for hash_output_key_type" do
      expect {
        described_class.new(hash_output_key_type: "string")
      }.to raise_error(
        Panko::CodeGen::DescriptorError,
        'Config#hash_output_key_type: invalid value "string"; must be :string or :symbol.'
      )
    end

    it "names the offending field and the observed value for json_column_emit" do
      expect {
        described_class.new(json_column_emit: :foo)
      }.to raise_error(
        ArgumentError,
        "Config#json_column_emit: invalid value :foo; must be :wire_format or :html_safe."
      )
    end
  end
end
