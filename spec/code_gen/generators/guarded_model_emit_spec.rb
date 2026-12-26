# frozen_string_literal: true

require "spec_helper"
require "panko/code_gen"

RSpec.describe "Specialized guarded-model emit" do
  let(:generator) { Panko::CodeGen::Generator }
  let(:guarded_config) { Panko::CodeGen::Config.new(guarded_model: true) }

  let(:descriptor) do
    Panko::CodeGen::Descriptor.new(
      name: "GuardedPlainPostSerializer",
      model: PlainPost,
      parent_class: Fixtures::BaseSerializer,
      attributes: [
        Panko::CodeGen::Attribute.new(name: :id, source: :id),
        Panko::CodeGen::Attribute.new(name: :title, source: :title)
      ],
      method_attributes: [],
      associations: []
    )
  end

  describe "compile" do
    it "raises CompileError for an anonymous Model (the guard needs a constant path)" do
      anonymous = Class.new(::ActiveRecord::Base) { self.table_name = "posts" }
      anonymous_descriptor = descriptor.with(model: anonymous)

      expect {
        generator.emit(anonymous_descriptor, output: :json, config: guarded_config)
      }.to raise_error(Panko::CodeGen::CompileError, /guarded_model requires a named Model class/)
    end
  end

  describe "runtime delegation" do
    let(:matching_record) { PlainPost.new(id: 1, title: "hi") }
    let(:hash_record) { {"id" => 1, "title" => "hi"} }
    let(:poro_record) { Struct.new(:id, :title).new(1, "hi") }

    %i[json hash].each do |mode|
      context "with #{mode} Output Mode" do
        let(:generated) do
          Panko::CodeGen.compile(descriptor, output: mode, config: guarded_config).new(descriptor: descriptor)
        end

        it "serializes a mixed batch - guard evaluated per record" do
          result = generated.serialize_many([matching_record, hash_record, poro_record])
          result = Oj.load(result) if mode == :json
          expect(result).to eq(Array.new(3) { {"id" => 1, "title" => "hi"} })
        end

        it "guards the filtered path too" do
          result = generated.serialize_many([matching_record, hash_record, poro_record], filters: {only: [:title]})
          result = Oj.load(result) if mode == :json
          expect(result).to eq(Array.new(3) { {"title" => "hi"} })
        end
      end
    end
  end
end
