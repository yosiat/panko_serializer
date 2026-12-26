# frozen_string_literal: true

require "spec_helper"
require "panko/code_gen"
require "shallow_generic"

RSpec.describe "Generated Class for Fixtures::ShallowGeneric" do
  let(:descriptor) { Fixtures::ShallowGeneric::DESCRIPTOR }
  let(:config) { Fixtures::ShallowGeneric::CONFIG }

  describe "#serialize_one" do
    %i[json hash].each do |mode|
      context "with #{mode} Output Mode" do
        let(:generated_class) { Panko::CodeGen.compile(descriptor, output: mode, config: config) }
        let(:expected) { Fixtures::ShallowGeneric.expected_output(mode) }

        it "serializes a Hash record (string keys)" do
          generated = generated_class.new(descriptor: descriptor)
          record = {"id" => 1, "title" => "hi"}
          expect(generated.serialize_one(record)).to eq(expected)
        end

        it "serializes a PORO Record (Struct)" do
          generated = generated_class.new(descriptor: descriptor)
          record = Struct.new(:id, :title).new(1, "hi")
          expect(generated.serialize_one(record)).to eq(expected)
        end
      end
    end
  end

  describe "#serialize_many" do
    expected_pair = {
      json: '[{"id":1,"title":"hi"},{"id":2,"title":"yo"}]',
      hash: [{"id" => 1, "title" => "hi"}, {"id" => 2, "title" => "yo"}].freeze
    }.freeze
    expected_empty = {json: "[]", hash: [].freeze}.freeze

    %i[json hash].each do |mode|
      context "with #{mode} Output Mode" do
        let(:generated_class) { Panko::CodeGen.compile(descriptor, output: mode, config: config) }
        let(:generated) { generated_class.new(descriptor: descriptor) }

        it "serializes an Array of Hash records" do
          records = [
            {"id" => 1, "title" => "hi"},
            {"id" => 2, "title" => "yo"}
          ]
          expect(generated.serialize_many(records)).to eq(expected_pair[mode])
        end

        it "serializes an empty Array to an empty collection" do
          expect(generated.serialize_many([])).to eq(expected_empty[mode])
        end

        it "serializes a mixed Array of Hash + PORO records via the per-element dispatcher" do
          records = [
            {"id" => 1, "title" => "hi"},
            Struct.new(:id, :title).new(2, "yo")
          ]
          expect(generated.serialize_many(records)).to eq(expected_pair[mode])
        end
      end
    end
  end

  describe ".compile" do
    it "returns a fresh, independent class on each call" do
      first = Panko::CodeGen.compile(descriptor, output: :json, config: config)
      second = Panko::CodeGen.compile(descriptor, output: :json, config: config)
      expect(first).not_to equal(second)
    end
  end
end
