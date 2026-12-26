# frozen_string_literal: true

require "spec_helper"
require "panko/code_gen"
require "shallow_specialized"

RSpec.describe "Generated Class for Fixtures::ShallowSpecialized" do
  let(:descriptor) { Fixtures::ShallowSpecialized::DESCRIPTOR }
  let(:config) { Fixtures::ShallowSpecialized::CONFIG }

  describe "#serialize_one - AR Records via the Specialized path" do
    %i[json hash].each do |mode|
      context "with #{mode} Output Mode" do
        let(:generated_class) { Panko::CodeGen.compile(descriptor, output: mode, config: config) }
        let(:generated) { generated_class.new(descriptor: descriptor) }

        it "emits the full expected output for a sanity AR record" do
          post = Post.create!(title: "hi", body: "world", views: 7)
          expected = case mode
          when :json
            %({"id":#{post.id},"title":"HI","headline":"HI (id=#{post.id})","static":42,"contextual":null})
          when :hash
            {
              "id" => post.id,
              "title" => "HI",
              "headline" => "HI (id=#{post.id})",
              "static" => 42,
              "contextual" => nil
            }
          end
          expect(generated.serialize_one(post)).to eq(expected)
        end

        it "threads context through an arity-2 MethodAttribute body" do
          post = Post.create!(title: "hi", body: "world", views: 1)
          output = generated.serialize_one(post, context: "ctx-value")
          case mode
          when :json then expect(output).to include(%("contextual":"ctx-value"))
          when :hash then expect(output["contextual"]).to eq("ctx-value")
          end
        end
      end
    end
  end

  describe "non-AR class in model: falls back to method dispatch" do
    def non_ar_record_class
      @non_ar_record_class ||= Struct.new(:id, :title)
    end

    def non_ar_descriptor
      @non_ar_descriptor ||= Panko::CodeGen::Descriptor.new(
        name: "NonArShallowSerializer",
        model: non_ar_record_class,
        parent_class: Fixtures::BaseSerializer,
        attributes: [
          Panko::CodeGen::Attribute.new(name: :id, source: :id),
          Panko::CodeGen::Attribute.new(name: :title, source: :title)
        ],
        method_attributes: [],
        associations: []
      )
    end

    %i[json hash].each do |mode|
      context "with #{mode} Output Mode" do
        let(:generated_class) { Panko::CodeGen.compile(non_ar_descriptor, output: mode, config: config) }
        let(:generated) { generated_class.new(descriptor: non_ar_descriptor) }

        it "serializes a non-AR Struct Record via method dispatch (no Hash branch, no _read_attribute)" do
          record = non_ar_record_class.new(1, "hello")
          expected = case mode
          when :json then '{"id":1,"title":"hello"}'
          when :hash then {"id" => 1, "title" => "hello"}
          end
          expect(generated.serialize_one(record)).to eq(expected)
        end
      end
    end
  end
end
