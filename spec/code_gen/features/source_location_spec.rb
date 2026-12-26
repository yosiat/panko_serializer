# frozen_string_literal: true

require "spec_helper"
require "panko/code_gen"
require "shallow_generic"

RSpec.describe "Compiled method source_location" do
  let(:descriptor) { Fixtures::ShallowGeneric::DESCRIPTOR }
  let(:config) { Fixtures::ShallowGeneric::CONFIG }

  describe "Compile retains the synthetic path" do
    it "stamps +(Panko::CodeGen: ShallowGenericSerializer/json)+ on a JSON-mode instance method" do
      klass = Panko::CodeGen.compile(descriptor, output: :json, config: config)
      path, line = klass.instance_method(:_write_one).source_location

      expect(path).to eq("(Panko::CodeGen: ShallowGenericSerializer/json)")
      expect(line).to be_a(Integer).and(be_positive)
    end

    it "stamps +(Panko::CodeGen: ShallowGenericSerializer/hash)+ on a Hash-mode instance method" do
      klass = Panko::CodeGen.compile(descriptor, output: :hash, config: config)
      path, line = klass.instance_method(:_to_hash).source_location

      expect(path).to eq("(Panko::CodeGen: ShallowGenericSerializer/hash)")
      expect(line).to be_a(Integer).and(be_positive)
    end
  end
end
