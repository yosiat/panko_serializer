# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "panko/code_gen"
require "shallow_generic"

RSpec.describe "Panko::CodeGen.dump (flat single-file)" do
  let(:descriptor) { Fixtures::ShallowGeneric::DESCRIPTOR }
  let(:config) { Fixtures::ShallowGeneric::CONFIG }

  describe "path: validation" do
    it "raises ArgumentError when path: is nil" do
      expect {
        Panko::CodeGen.dump(descriptor, output: :json, config: config, path: nil)
      }.to raise_error(ArgumentError, /path:/)
    end

    it "raises ArgumentError when path: is a Symbol" do
      expect {
        Panko::CodeGen.dump(descriptor, output: :json, config: config, path: :foo)
      }.to raise_error(ArgumentError, /path:/)
    end

    it "raises ArgumentError when path: is an empty String" do
      expect {
        Panko::CodeGen.dump(descriptor, output: :json, config: config, path: "")
      }.to raise_error(ArgumentError, /path:/)
    end
  end

  describe "successful write" do
    it "returns the caller-supplied path:" do
      Dir.mktmpdir do |dir|
        target = File.join(dir, "shallow_generic_json.rb")
        result = Panko::CodeGen.dump(descriptor, output: :json, config: config, path: target)
        expect(result).to eq(target)
      end
    end
  end
end
