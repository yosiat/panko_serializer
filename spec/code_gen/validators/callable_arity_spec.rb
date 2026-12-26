# frozen_string_literal: true

require "panko/code_gen"

RSpec.describe Panko::CodeGen::Validators::CallableArity do
  let(:config) { Panko::CodeGen::Config.new }

  def descriptor_with(name: "PostDescriptor", method_attributes: [], associations: [])
    Panko::CodeGen::Descriptor.new(
      name: name,
      model: nil,
      parent_class: Fixtures::BaseSerializer,
      attributes: [],
      method_attributes: method_attributes,
      associations: associations
    )
  end

  def method_attribute(name, body)
    Panko::CodeGen::MethodAttribute.new(name: name, body: body)
  end

  describe ".validate - MethodAttribute#body arity" do
    {
      0 => -> { :ok },
      1 => ->(_record) { :ok },
      2 => ->(_record, _context) { :ok },
      3 => ->(_record, _context, _scope) { :ok }
    }.each do |arity, body|
      it "passes for arity #{arity}" do
        descriptor = descriptor_with(method_attributes: [method_attribute(:fld, body)])
        expect {
          described_class.validate(descriptor, output: :json, config: config)
        }.not_to raise_error
      end
    end

    {
      4 => ->(_a, _b, _c, _d) { :ok },
      -1 => ->(*_args) { :ok },
      -2 => ->(_a, *_rest) { :ok },
      -3 => ->(_a, _b, *_rest) { :ok }
    }.each do |arity, body|
      it "raises ArityError for arity #{arity}" do
        descriptor = descriptor_with(method_attributes: [method_attribute(:likes_count, body)])
        expect {
          described_class.validate(descriptor, output: :json, config: config)
        }.to raise_error(
          Panko::CodeGen::ArityError,
          "PostDescriptor#likes_count: MethodAttribute#body has arity #{arity}; must be 0, 1, 2, or 3."
        )
      end
    end

    it "skips Symbol-body MethodAttributes (no .arity call on Symbol) - S18.2" do
      descriptor = Panko::CodeGen::Descriptor.new(
        name: "PostDescriptor", model: nil,
        attributes: [],
        method_attributes: [method_attribute(:greeting, :greeting)],
        associations: [],
        parent_class: Object
      )
      expect {
        described_class.validate(descriptor, output: :json, config: config)
      }.not_to raise_error
    end
  end

  describe ".validate - Association#if arity" do
    let(:inner) {
      Panko::CodeGen::Descriptor.new(
        name: "InnerDescriptor", model: nil,
        parent_class: Fixtures::BaseSerializer,
        attributes: [], method_attributes: [], associations: []
      )
    }

    it "raises ArityError for arity 4 if:" do
      assoc = Panko::CodeGen::Association.new(
        name: :author, kind: :has_one, descriptor: inner, if: ->(_a, _b, _c, _d) { true }
      )
      descriptor = descriptor_with(associations: [assoc])
      expect {
        described_class.validate(descriptor, output: :json, config: config)
      }.to raise_error(
        Panko::CodeGen::ArityError,
        "PostDescriptor#author: Association#if has arity 4; must be 0, 1, 2, or 3."
      )
    end
  end

  describe ".validate - nested Descriptor walk" do
    it "raises when a Method Attribute one level deep has bad arity" do
      inner = Panko::CodeGen::Descriptor.new(
        name: "AuthorDescriptor", model: nil,
        parent_class: Fixtures::BaseSerializer,
        attributes: [],
        method_attributes: [method_attribute(:full_name, ->(_a, _b, _c, _d) { :ok })],
        associations: []
      )
      assoc = Panko::CodeGen::Association.new(name: :author, kind: :has_one, descriptor: inner)
      outer = descriptor_with(associations: [assoc])
      expect {
        described_class.validate(outer, output: :json, config: config)
      }.to raise_error(
        Panko::CodeGen::ArityError,
        "AuthorDescriptor#full_name: MethodAttribute#body has arity 4; must be 0, 1, 2, or 3."
      )
    end
  end

  describe ".validate - cycle handling" do
    it "does not infinite-loop on a self-referencing Descriptor" do
      # Appending to the unfrozen associations Array after construction builds the cycle.
      parent = Panko::CodeGen::Descriptor.new(
        name: "CommentDescriptor", model: nil, attributes: [],
        parent_class: Fixtures::BaseSerializer,
        method_attributes: [method_attribute(:body, ->(_r) { :ok })],
        associations: []
      )
      parent.associations << Panko::CodeGen::Association.new(
        name: :replies, kind: :has_many, descriptor: parent
      )
      expect {
        described_class.validate(parent, output: :json, config: config)
      }.not_to raise_error
    end
  end

  describe ".validate - no Generated Class produced on raise" do
    it "raises before Panko::CodeGen.compile emits any source" do
      bad = descriptor_with(method_attributes: [method_attribute(:bad, ->(_a, _b, _c, _d) { :ok })])
      generated_class = nil
      expect {
        generated_class = Panko::CodeGen.compile(bad, output: :json, config: config)
      }.to raise_error(Panko::CodeGen::ArityError)
      expect(generated_class).to be_nil
    end
  end
end
