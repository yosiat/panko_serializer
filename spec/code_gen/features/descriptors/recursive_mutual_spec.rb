# frozen_string_literal: true

require "spec_helper"
require "panko/code_gen"
require "recursive_mutual"

RSpec.describe "Generated Class for Fixtures::RecursiveMutual" do
  let(:descriptor) { Fixtures::RecursiveMutual::DESCRIPTOR }
  let(:config) { Fixtures::RecursiveMutual::CONFIG }

  describe "#serialize_one - finite Folder/Item cycle" do
    %i[json hash].each do |mode|
      context "with #{mode} Output Mode" do
        let(:generated_class) { Panko::CodeGen.compile(descriptor, output: mode, config: config) }
        let(:generated) { generated_class.new(descriptor: descriptor) }

        it "serializes a Folder → Item → Folder chain (2-deep, inner Folder with no items)" do
          inner = Folder.create!(name: "inner")
          root = Folder.create!(name: "root")
          item = Item.create!(name: "item-1", folder: root, subfolder: inner)
          root.reload
          expected = case mode
          when :json
            %({"id":#{root.id},"name":"root","items":[) +
              %({"id":#{item.id},"name":"item-1","subfolder":) +
              %({"id":#{inner.id},"name":"inner","items":[]}}]})
          when :hash
            {
              "id" => root.id,
              "name" => "root",
              "items" => [
                {
                  "id" => item.id,
                  "name" => "item-1",
                  "subfolder" => {"id" => inner.id, "name" => "inner", "items" => []}
                }
              ]
            }
          end
          expect(generated.serialize_one(root)).to eq(expected)
        end
      end
    end
  end

  describe "Mutual-recursion wiring - one Generated Class instance per unique Descriptor" do
    let(:generated_class) { Panko::CodeGen.compile(descriptor, output: :json, config: config) }
    let(:generated) { generated_class.new(descriptor: descriptor) }

    it "the chain Folder@child_0.@child_0 collapses back to the outer Folder instance" do
      inner_serializer = generated.instance_variable_get(:@child_0)
      back_to_outer = inner_serializer.instance_variable_get(:@child_0)
      expect(back_to_outer).to equal(generated)
    end

    it "two separate constructions of the same Descriptor produce independent instance graphs (each Compile call's cache is per-call)" do
      a = generated_class.new(descriptor: descriptor)
      b = generated_class.new(descriptor: descriptor)
      expect(a).not_to equal(b)
      expect(a.instance_variable_get(:@child_0)).not_to equal(b.instance_variable_get(:@child_0))
    end
  end
end
