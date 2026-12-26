# frozen_string_literal: true

require "spec_helper"
require "panko/code_gen"

RSpec.describe "has_many whose Source returns nil" do
  def child_descriptor(model: nil, name: "ChildSerializer")
    Panko::CodeGen::Descriptor.new(
      name: name,
      model: model,
      parent_class: Fixtures::BaseSerializer,
      attributes: [
        Panko::CodeGen::Attribute.new(name: :id, source: :id),
        Panko::CodeGen::Attribute.new(name: :title, source: :title)
      ],
      method_attributes: [],
      associations: []
    )
  end

  def generated(mode, **association_options)
    descriptor = Panko::CodeGen::Descriptor.new(
      name: "ParentSerializer",
      model: nil,
      parent_class: Fixtures::BaseSerializer,
      attributes: [Panko::CodeGen::Attribute.new(name: :id, source: :id)],
      method_attributes: [],
      associations: [
        Panko::CodeGen::Association.new(
          name: :children, kind: :has_many, descriptor: child_descriptor, **association_options
        )
      ]
    )
    Panko::CodeGen.compile(descriptor, output: mode).new(descriptor: descriptor)
  end

  let(:record) { {"id" => 1, "children" => nil} }

  {json: '{"id":1,"children":null}', hash: {"id" => 1, "children" => nil}}.each do |mode, expected|
    context "with #{mode} mode" do
      it "writes null" do
        expect(generated(mode).serialize_one(record)).to eq(expected)
      end

      it "writes null when a filter keeps the whole child" do
        expect(generated(mode).serialize_one(record, filters: {only: [:id, :children]})).to eq(expected)
      end

      it "writes null when a filter narrows the child" do
        expect(generated(mode).serialize_one(record, filters: {children: {only: [:id]}})).to eq(expected)
      end

      it "writes null behind a truthy if:" do
        expect(generated(mode, if: ->(_r, _c) { true }).serialize_one(record)).to eq(expected)
      end

      it "writes null when the Association has variants" do
        variants = [child_descriptor(model: PlainPost, name: "ChildSerializer_Post")]
        expect(generated(mode, variants: variants).serialize_one(record)).to eq(expected)
      end
    end
  end
end
