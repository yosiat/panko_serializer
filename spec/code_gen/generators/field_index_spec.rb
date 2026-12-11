# frozen_string_literal: true

require "spec_helper"
require "panko/code_gen"
require "shallow_generic"
require "recursive_self"
require "recursive_mutual"
require_relative "../support/field_index_parity_matcher"

RSpec.describe Panko::CodeGen::Generators::FieldIndex do
  describe "field-index parity invariant" do
    config = Panko::CodeGen::Config.new

    leaf = Panko::CodeGen::Descriptor.new(
      name: "FieldIndexParityLeafSerializer",
      model: nil,
      parent_class: Fixtures::BaseSerializer,
      attributes: [Panko::CodeGen::Attribute.new(name: :id, source: :id)],
      method_attributes: [],
      associations: []
    )

    leaf_many = Panko::CodeGen::Descriptor.new(
      name: "FieldIndexParityLeafManySerializer",
      model: nil,
      parent_class: Fixtures::BaseSerializer,
      attributes: [Panko::CodeGen::Attribute.new(name: :id, source: :id)],
      method_attributes: [],
      associations: []
    )

    attributes_and_method_attributes = Panko::CodeGen::Descriptor.new(
      name: "FieldIndexParityAttrsAndMethodAttrsSerializer",
      model: nil,
      parent_class: Fixtures::BaseSerializer,
      attributes: [
        Panko::CodeGen::Attribute.new(name: :id, source: :id),
        Panko::CodeGen::Attribute.new(name: :title, source: :title)
      ],
      method_attributes: [
        Panko::CodeGen::MethodAttribute.new(name: :slug, body: ->(record) { record["title"] }),
        Panko::CodeGen::MethodAttribute.new(name: :computed, body: -> { 42 })
      ],
      associations: []
    )

    attributes_and_associations = Panko::CodeGen::Descriptor.new(
      name: "FieldIndexParityAttrsAndAssocsSerializer",
      model: nil,
      parent_class: Fixtures::BaseSerializer,
      attributes: [
        Panko::CodeGen::Attribute.new(name: :id, source: :id),
        Panko::CodeGen::Attribute.new(name: :title, source: :title)
      ],
      method_attributes: [],
      associations: [
        Panko::CodeGen::Association.new(name: :author, kind: :has_one, descriptor: leaf),
        Panko::CodeGen::Association.new(name: :tags, kind: :has_many, descriptor: leaf_many)
      ]
    )

    full_mix_leaf = Panko::CodeGen::Descriptor.new(
      name: "FieldIndexParityFullMixLeafSerializer",
      model: nil,
      parent_class: Fixtures::BaseSerializer,
      attributes: [Panko::CodeGen::Attribute.new(name: :id, source: :id)],
      method_attributes: [],
      associations: []
    )

    full_mix_leaf_many = Panko::CodeGen::Descriptor.new(
      name: "FieldIndexParityFullMixLeafManySerializer",
      model: nil,
      parent_class: Fixtures::BaseSerializer,
      attributes: [Panko::CodeGen::Attribute.new(name: :id, source: :id)],
      method_attributes: [],
      associations: []
    )

    full_mix = Panko::CodeGen::Descriptor.new(
      name: "FieldIndexParityFullMixSerializer",
      model: nil,
      parent_class: Fixtures::BaseSerializer,
      attributes: [
        Panko::CodeGen::Attribute.new(name: :id, source: :id),
        Panko::CodeGen::Attribute.new(name: :title, source: :title)
      ],
      method_attributes: [
        Panko::CodeGen::MethodAttribute.new(name: :slug, body: ->(record) { record["title"] })
      ],
      associations: [
        Panko::CodeGen::Association.new(name: :author, kind: :has_one, descriptor: full_mix_leaf),
        Panko::CodeGen::Association.new(name: :tags, kind: :has_many, descriptor: full_mix_leaf_many)
      ]
    )

    aliased_leaf = Panko::CodeGen::Descriptor.new(
      name: "FieldIndexParityAliasedLeafSerializer",
      model: nil,
      parent_class: Fixtures::BaseSerializer,
      attributes: [Panko::CodeGen::Attribute.new(name: :id, source: :id)],
      method_attributes: [],
      associations: []
    )

    aliased_association = Panko::CodeGen::Descriptor.new(
      name: "FieldIndexParityAliasedAssocSerializer",
      model: nil,
      parent_class: Fixtures::BaseSerializer,
      attributes: [Panko::CodeGen::Attribute.new(name: :id, source: :id)],
      method_attributes: [],
      associations: [
        Panko::CodeGen::Association.new(name: :history, kind: :has_many, descriptor: aliased_leaf, source: :comments)
      ]
    )

    wide_attributes = Panko::CodeGen::Descriptor.new(
      name: "FieldIndexParityWideAttributesSerializer",
      model: nil,
      parent_class: Fixtures::BaseSerializer,
      attributes: (0...65).map { |i| Panko::CodeGen::Attribute.new(name: :"f#{i}", source: :"f#{i}") },
      method_attributes: [],
      associations: []
    )

    cases = {
      "attributes only" => Fixtures::ShallowGeneric::DESCRIPTOR,
      "attributes + method attributes" => attributes_and_method_attributes,
      "attributes + associations (has_one + has_many)" => attributes_and_associations,
      "full mix (attributes + method attributes + associations)" => full_mix,
      "aliased association (source != name)" => aliased_association,
      "recursive self-reference" => Fixtures::RecursiveSelf::DESCRIPTOR,
      "mutual recursion" => Fixtures::RecursiveMutual::DESCRIPTOR,
      "wide attributes (> 62 fields, multi-word bitmask)" => wide_attributes
    }

    cases.each do |label, descriptor|
      %i[json hash].each do |mode|
        context "with #{label} (#{mode} mode)" do
          it "every `if (mW & BIT) == 0` wrapper's index matches FIELD_INDEX[name]" do
            source = Panko::CodeGen::Generator.emit(descriptor, output: mode, config: config)
            expect(source).to have_field_index_parity
          end
        end
      end
    end

    context "with an aliased association (source != name)" do
      it "keys the association by its source, not its output name" do
        expect(described_class.build(aliased_association)).to eq(id: 0, comments: 1)
      end
    end
  end
end
