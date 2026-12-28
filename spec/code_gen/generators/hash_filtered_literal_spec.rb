# frozen_string_literal: true

require "spec_helper"
require "panko/code_gen"
require "filtered_literal_specialized"

RSpec.describe "HashSink filtered Hash literal emit" do
  names = %i[a b c d e f g h i]

  def build_descriptor(names, associations: [], method_attributes: [])
    Panko::CodeGen::Descriptor.new(
      name: "FilteredLiteral#{names.size}Serializer",
      model: nil,
      parent_class: Fixtures::BaseSerializer,
      attributes: names.map { |name| Panko::CodeGen::Attribute.new(name: name, source: name) },
      method_attributes: method_attributes,
      associations: associations
    )
  end

  def filtered_body(descriptor, config = Panko::CodeGen::Config.new)
    Panko::CodeGen::Generator.emit(descriptor, output: :hash, config: config)
      .split("def _to_hash(").last.split("def _to_hash_unfiltered(").first
  end

  def literal?(body)
    body.match?(/result = \{$/)
  end

  it "uses the literal only for 4 to 8 attributes" do
    with_literal = (1..9).select { |size| literal?(filtered_body(build_descriptor(names.first(size)))) }

    expect(with_literal).to eq([4, 5, 6, 7, 8])
  end

  it "does not use the literal under omit_nil_attributes" do
    config = Panko::CodeGen::Config.new(omit_nil_attributes: true)

    expect(literal?(filtered_body(build_descriptor(names.first(5)), config))).to be(false)
  end

  # Attribute counts on both sides of each limit, plus an association and a method attribute after the literal.
  [3, 4, 5, 8, 9].each do |size|
    it "writes the same keys in the same order for every filter over #{size} attributes" do
      child = build_descriptor(%i[id])
      descriptor = build_descriptor(
        names.first(size),
        associations: [Panko::CodeGen::Association.new(name: :child, kind: :has_one, descriptor: child, source: :child)],
        method_attributes: [Panko::CodeGen::MethodAttribute.new(name: :last, body: -> { 1 })]
      )
      instance = Panko::CodeGen.compile(descriptor, output: :hash, config: Panko::CodeGen::Config.new).new(descriptor: descriptor)
      record = names.first(size).to_h { |name| [name.to_s, (name == :b) ? nil : name.to_s] }.merge("child" => {"id" => 1})
      full = instance.serialize_one(record).to_a
      fields = names.first(size) + %i[child last]

      (1...(1 << fields.size)).each do |mask|
        dropped = fields.select.with_index { |_, index| mask[index] == 1 }
        expected = full.reject { |key, _| dropped.include?(key.to_sym) }
        expect(instance.serialize_one(record, filters: {except: dropped}).to_a).to eq(expected)
      end
    end
  end

  # Reloaded, so the datetime comes as the raw database string.
  it "writes the same values as the unfiltered path for every filter over a model" do
    descriptor = Fixtures::FilteredLiteralSpecialized::DESCRIPTOR
    instance = Panko::CodeGen.compile(descriptor, output: :hash, config: Panko::CodeGen::Config.new).new(descriptor: descriptor)
    record = Event.create!(name: "launch", seats: 7, online: true, starts_at: Time.utc(2025, 1, 2, 3, 4, 5)).reload
    full = instance.serialize_one(record).to_a
    fields = descriptor.attributes.map(&:name)

    expect(full.last).to eq(["starts_at", "2025-01-02T03:04:05.000Z"])
    (0..fields.size).flat_map { |count| fields.combination(count).to_a }.each do |dropped|
      expected = full.reject { |key, _| dropped.include?(key.to_sym) }
      expect(instance.serialize_one(record, filters: {except: dropped}).to_a).to eq(expected)
    end
  end

  it "does not read a dropped attribute" do
    descriptor = build_descriptor(names.first(5))
    instance = Panko::CodeGen.compile(descriptor, output: :hash, config: Panko::CodeGen::Config.new).new(descriptor: descriptor)
    record = Struct.new(:a, :b, :d, :e).new(1, 2, 4, 5)

    expect(instance.serialize_one(record, filters: {except: [:c]})).to eq("a" => 1, "b" => 2, "d" => 4, "e" => 5)
  end
end
