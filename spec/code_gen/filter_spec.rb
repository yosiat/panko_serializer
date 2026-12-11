# frozen_string_literal: true

require "spec_helper"
require "panko/code_gen"

RSpec.describe Panko::CodeGen::Filter do
  describe ".wrap" do
    it "returns Filter::None for nil" do
      expect(described_class.wrap(nil)).to equal(Panko::CodeGen::Filter::None)
    end

    it "returns Filter::None for an empty Hash" do
      expect(described_class.wrap({})).to equal(Panko::CodeGen::Filter::None)
    end

    it "returns Filter::None for nil even when a +field_index+ is supplied" do
      expect(described_class.wrap(nil, {id: 0})).to equal(Panko::CodeGen::Filter::None)
    end

    it "returns a Filter::Indexed::Mask for a non-empty Hash" do
      indexed = described_class.wrap({only: [:id]}, {id: 0, title: 1})
      expect(indexed).to be_a(Panko::CodeGen::Filter::Indexed::Mask)
    end

    it "raises ArgumentError when a non-empty Hash is wrapped without a +field_index+" do
      expect { described_class.wrap({only: [:id]}) }
        .to raise_error(ArgumentError, /field_index/)
    end

    describe "1-key fast paths" do
      let(:field_index) { {id: 0, title: 1, author: 2} }

      it "fast-paths {only: Array} and validates missing field_index" do
        expect { described_class.wrap({only: [:id]}) }
          .to raise_error(ArgumentError, /field_index/)

        filter = described_class.wrap({only: [:id]}, field_index)
        expect(filter).to be_a(Panko::CodeGen::Filter::Indexed::Mask)
        expect(filter.drops?(0)).to be(false)
        expect(filter.drops?(1)).to be(true)
        expect(filter.drops?(2)).to be(true)
        expect(filter.child(:author, {name: 0})).to equal(Panko::CodeGen::Filter::None)
      end

      it "fast-paths {except: Array} and validates missing field_index" do
        expect { described_class.wrap({except: [:id]}) }
          .to raise_error(ArgumentError, /field_index/)

        filter = described_class.wrap({except: [:id]}, field_index)
        expect(filter).to be_a(Panko::CodeGen::Filter::Indexed::Mask)
        expect(filter.drops?(0)).to be(true)
        expect(filter.drops?(1)).to be(false)
        expect(filter.drops?(2)).to be(false)
        expect(filter.child(:author, {name: 0})).to equal(Panko::CodeGen::Filter::None)
      end

      it "drops all fields for {only: []}" do
        filter = described_class.wrap({only: []}, field_index)
        expect(filter.drops?(0)).to be(true)
        expect(filter.drops?(1)).to be(true)
        expect(filter.drops?(2)).to be(true)
      end

      it "drops nothing for {except: []}" do
        filter = described_class.wrap({except: []}, field_index)
        expect(filter.drops?(0)).to be(false)
        expect(filter.drops?(1)).to be(false)
        expect(filter.drops?(2)).to be(false)
      end

      it "drops nothing for {only: nil} or {except: nil}" do
        expect(described_class.wrap({only: nil}, field_index).drops?(0)).to be(false)
        expect(described_class.wrap({except: nil}, field_index).drops?(0)).to be(false)
      end
    end

    describe ":only + :except co-supplied" do
      it "raises ArgumentError when supplied at the top level" do
        expect { described_class.wrap({only: [:id], except: [:title]}, {id: 0, title: 1}) }
          .to raise_error(ArgumentError, /only.*except/i)
      end

      it "raises ArgumentError when supplied at a nested Association level" do
        expect {
          described_class.wrap({author: {only: [:id], except: [:name]}}, {id: 0, author: 1})
        }.to raise_error(ArgumentError, /only.*except/i)
      end

      it "raises ArgumentError when supplied at a deeply-nested level" do
        expect {
          described_class.wrap(
            {comments: {replies: {only: [:id], except: [:body]}}},
            {id: 0, comments: 1}
          )
        }.to raise_error(ArgumentError, /only.*except/i)
      end

      it "raises ArgumentError when co-supplied under an unknown top-level Source key" do
        # A typo in a Source name must not turn the misuse into a silently unfiltered result.
        expect {
          described_class.wrap(
            {totally_unknown: {only: [:a], except: [:b]}},
            {id: 0, title: 1}
          )
        }.to raise_error(ArgumentError, /only.*except/i)
      end

      it "does not raise when only +:only+ is supplied at every level" do
        expect {
          described_class.wrap({only: [:id], author: {only: [:name]}}, {id: 0, author: 1})
        }.not_to raise_error
      end

      it "does not raise when only +:except+ is supplied at every level" do
        expect {
          described_class.wrap({except: [:id], author: {except: [:name]}}, {id: 0, author: 1})
        }.not_to raise_error
      end

      it "does not raise when +:only+ at parent and +:except+ at a child are split across levels" do
        expect {
          described_class.wrap({only: [:id, :author], author: {except: [:name]}}, {id: 0, author: 1})
        }.not_to raise_error
      end
    end
  end

  describe "::None" do
    let(:none) { Panko::CodeGen::Filter::None }

    it "is frozen" do
      expect(none).to be_frozen
    end

    it "is a stable singleton via #equal?" do
      expect(none).to equal(Panko::CodeGen::Filter::None)
    end

    it "drops? returns false for any integer index" do
      expect(none.drops?(0)).to be(false)
      expect(none.drops?(42)).to be(false)
    end

    it "exposes drops_mask = 0 and frozen zero-filled drops_masks" do
      expect(none.drops_mask).to eq(0)
      expect(none.drops_masks).to equal(Panko::CodeGen::Filter::None::ZERO_MASKS)
      expect(none.drops_masks).to be_frozen
      expect(none.drops_masks).to all(eq(0))
    end

    it "child returns self for any source name (field_index unread on the no-filter path)" do
      expect(none.child(:author, {id: 0, name: 1})).to equal(none)
      expect(none.child(:comments, {id: 0, body: 1})).to equal(none)
    end
  end

  describe "::Indexed" do
    describe ".build" do
      it "returns an Indexed::Mask with an Integer drops_mask at 62 entries" do
        field_index = (0...62).each_with_object({}) { |i, h| h[:"f#{i}"] = i }
        expect(field_index.size).to eq(62)
        filter = Panko::CodeGen::Filter::Indexed.build({only: [:f0]}, field_index)
        expect(filter).to be_a(Panko::CodeGen::Filter::Indexed::Mask)
        expect(filter.drops_mask).to be_an(Integer)
      end

      it "returns an Indexed::Mask with an Array drops_masks at 63+ entries" do
        field_index = (0...63).each_with_object({}) { |i, h| h[:"f#{i}"] = i }
        expect(field_index.size).to eq(63)
        filter = Panko::CodeGen::Filter::Indexed.build({only: [:f0]}, field_index)
        expect(filter).to be_a(Panko::CodeGen::Filter::Indexed::Mask)
        expect(filter.drops_masks).to be_an(Array)
      end
    end

    shared_examples "an Indexed Filter" do |field_count:|
      let(:field_index) do
        (0...field_count).each_with_object({}) { |i, h| h[:"f#{i}"] = i }
      end

      describe "#drops?" do
        it "drops every Field except the listed +only:+ names" do
          last = field_count - 1
          filter = Panko::CodeGen::Filter::Indexed.build({only: [:f0, :f3, :"f#{last}"]}, field_index)
          expect(filter.drops?(0)).to be(false)
          expect(filter.drops?(1)).to be(true)
          expect(filter.drops?(2)).to be(true)
          expect(filter.drops?(3)).to be(false)
          expect(filter.drops?(last)).to be(false)
          expect(filter.drops?(last - 1)).to be(true) if last - 1 > 3
        end

        it "drops every Field when +only:+ is empty" do
          filter = Panko::CodeGen::Filter::Indexed.build({only: []}, field_index)
          field_count.times do |i|
            expect(filter.drops?(i)).to be(true)
          end
        end

        it "keeps every Field except the listed +except:+ names" do
          last = field_count - 1
          filter = Panko::CodeGen::Filter::Indexed.build({except: [:f1, :"f#{last}"]}, field_index)
          expect(filter.drops?(0)).to be(false)
          expect(filter.drops?(1)).to be(true)
          expect(filter.drops?(2)).to be(false)
          expect(filter.drops?(last)).to be(true)
        end

        it "drops nothing when neither +only:+ nor +except:+ is supplied" do
          filter = Panko::CodeGen::Filter::Indexed.build({comments: {only: [:id]}}, field_index)
          field_count.times do |i|
            expect(filter.drops?(i)).to be(false)
          end
        end

        it "drops nothing when +only:+ is nil while keeping nested child filters" do
          filter = Panko::CodeGen::Filter::Indexed.build({only: nil, author: {only: [:id]}}, field_index)
          field_count.times do |i|
            expect(filter.drops?(i)).to be(false)
          end
          child = filter.child(:author, {id: 0, name: 1})
          expect(child.drops?(0)).to be(false)
          expect(child.drops?(1)).to be(true)
        end

        it "ignores names in +only:+ that do not appear in field_index" do
          filter = Panko::CodeGen::Filter::Indexed.build({only: [:f0, :unknown]}, field_index)
          expect(filter.drops?(0)).to be(false)
          expect(filter.drops?(1)).to be(true)
        end

        it "lets +only:+ win when both +only:+ and +except:+ reach Indexed.build directly (validation lives at Filter.wrap)" do
          filter = Panko::CodeGen::Filter::Indexed.build({only: [:f0], except: [:f1]}, field_index)
          expect(filter.drops?(0)).to be(false)
          expect(filter.drops?(1)).to be(true)
          expect(filter.drops?(2)).to be(true)
        end

        it "returns false safely for out-of-range indices" do
          filter = Panko::CodeGen::Filter::Indexed.build({only: [:f0]}, field_index)
          expect(filter.drops?(-1)).to be(false)
          expect(filter.drops?(field_count)).to be(false)
          expect(filter.drops?(field_count + 500)).to be(false)
        end
      end

      describe "#child" do
        let(:child_field_index) { {id: 0, name: 1} }

        it "returns the same cached object on repeated calls within one call" do
          filter = Panko::CodeGen::Filter::Indexed.build({author: {only: [:id]}}, field_index)
          first = filter.child(:author, child_field_index)
          second = filter.child(:author, child_field_index)
          expect(first).to equal(second)
        end

        it "caches distinct resolved masks when the same Source is called with different field_index objects" do
          filter = Panko::CodeGen::Filter::Indexed.build({author: {only: [:id]}}, field_index)
          fi_a = {id: 0, name: 1}
          fi_b = {name: 0, id: 1}

          child_a = filter.child(:author, fi_a)
          child_b = filter.child(:author, fi_b)

          expect(child_a).not_to equal(child_b)
          expect(child_a.drops?(0)).to be(false)
          expect(child_a.drops?(1)).to be(true)
          expect(child_b.drops?(0)).to be(true)
          expect(child_b.drops?(1)).to be(false)

          expect(filter.child(:author, fi_a)).to equal(child_a)
          expect(filter.child(:author, fi_b)).to equal(child_b)
        end

        it "materializes a real child Indexed::Mask when the sub-hash is non-empty" do
          filter = Panko::CodeGen::Filter::Indexed.build({author: {only: [:id]}}, field_index)
          child = filter.child(:author, child_field_index)
          expect(child).to be_a(Panko::CodeGen::Filter::Indexed::Mask)
          expect(child.drops?(0)).to be(false) # :id kept by :only
          expect(child.drops?(1)).to be(true)  # :name dropped by :only
        end

        it "returns Filter::None for a Source not present in the caller hash" do
          filter = Panko::CodeGen::Filter::Indexed.build({only: [:f0]}, field_index)
          expect(filter.child(:author, child_field_index)).to equal(Panko::CodeGen::Filter::None)
        end

        it "returns Filter::None for a Source whose sub-hash is empty" do
          filter = Panko::CodeGen::Filter::Indexed.build({author: {}}, field_index)
          expect(filter.child(:author, child_field_index)).to equal(Panko::CodeGen::Filter::None)
        end

        it "returns Filter::None for a Source whose value is non-Hash (silently ignored)" do
          filter = Panko::CodeGen::Filter::Indexed.build({author: 123, comments: nil}, field_index)
          expect(filter.child(:author, child_field_index)).to equal(Panko::CodeGen::Filter::None)
          expect(filter.child(:comments, child_field_index)).to equal(Panko::CodeGen::Filter::None)
        end
      end
    end

    context "with field_count = 5" do
      include_examples "an Indexed Filter", field_count: 5
    end

    context "with field_count = 62" do
      include_examples "an Indexed Filter", field_count: 62
    end

    context "with field_count = 63" do
      include_examples "an Indexed Filter", field_count: 63
    end

    context "with field_count = 70" do
      include_examples "an Indexed Filter", field_count: 70
    end

    context "with field_count = 124 (exact two-word boundary)" do
      include_examples "an Indexed Filter", field_count: 124
    end

    context "with field_count = 130" do
      include_examples "an Indexed Filter", field_count: 130
    end
  end

  describe "end-to-end via Generated Class" do
    def descriptor_with_attribute_names(names)
      Panko::CodeGen::Descriptor.new(
        name: "FilterEndToEnd_#{names.size}",
        model: nil,
        parent_class: Fixtures::BaseSerializer,
        attributes: names.map { |n| Panko::CodeGen::Attribute.new(name: n, source: n) },
        method_attributes: [],
        associations: []
      )
    end

    it "serializes only the +only:+ Fields on a narrow Descriptor" do
      descriptor = descriptor_with_attribute_names([:id, :title, :body])
      generated = Panko::CodeGen.compile(descriptor, output: :json).new(descriptor: descriptor)
      record = {"id" => 1, "title" => "hi", "body" => "long"}
      expect(generated.serialize_one(record, filters: {only: [:id]})).to eq('{"id":1}')
    end

    it "omits the +except:+ Fields on a narrow Descriptor" do
      descriptor = descriptor_with_attribute_names([:id, :title, :body])
      generated = Panko::CodeGen.compile(descriptor, output: :json).new(descriptor: descriptor)
      record = {"id" => 1, "title" => "hi", "body" => "long"}
      expect(generated.serialize_one(record, filters: {except: [:body]})).to eq('{"id":1,"title":"hi"}')
    end

    it "handles 62-field boundary in :json and :hash modes" do
      names = (1..62).map { |i| :"f#{i}" }
      descriptor = descriptor_with_attribute_names(names)
      record = names.each_with_object({}) { |n, h| h[n.to_s] = n.to_s }

      json_gen = Panko::CodeGen.compile(descriptor, output: :json).new(descriptor: descriptor)
      expect(json_gen.serialize_one(record, filters: {only: [:f1, :f62]})).to eq('{"f1":"f1","f62":"f62"}')

      hash_gen = Panko::CodeGen.compile(descriptor, output: :hash).new(descriptor: descriptor)
      expect(hash_gen.serialize_one(record, filters: {only: [:f1, :f62]})).to eq("f1" => "f1", "f62" => "f62")
    end

    it "handles 63-field boundary and 130-field multi-word Descriptors" do
      [63, 130].each do |count|
        names = (1..count).map { |i| :"f#{i}" }
        descriptor = descriptor_with_attribute_names(names)
        record = names.each_with_object({}) { |n, h| h[n.to_s] = n.to_s }
        last = :"f#{count}"

        kept = [:f1, :f62, :f63, last].uniq
        json_gen = Panko::CodeGen.compile(descriptor, output: :json).new(descriptor: descriptor)
        expect(json_gen.serialize_one(record, filters: {only: kept}))
          .to eq(Oj.dump(kept.to_h { |k| [k.to_s, k.to_s] }, mode: :rails))

        excepted = [:f1, :f63, last].uniq
        hash_gen = Panko::CodeGen.compile(descriptor, output: :hash).new(descriptor: descriptor)
        out = hash_gen.serialize_one(record, filters: {except: excepted})
        expect(out.size).to eq(count - excepted.size)
        expect(out).not_to have_key("f1")
        expect(out).not_to have_key("f63")
        expect(out).not_to have_key(last.to_s)
        expect(out["f62"]).to eq("f62")
      end
    end

    it "serializes only the +only:+ Fields on a wide Descriptor" do
      names = (1..70).map { |i| :"f#{i}" }
      descriptor = descriptor_with_attribute_names(names)
      generated = Panko::CodeGen.compile(descriptor, output: :json).new(descriptor: descriptor)
      record = names.each_with_object({}) { |n, h| h[n.to_s] = n.to_s }
      output = generated.serialize_one(record, filters: {only: [:f1, :f70]})
      expect(output).to eq('{"f1":"f1","f70":"f70"}')
    end

    it "omits the +except:+ Fields on a wide Descriptor in :hash mode" do
      names = (1..70).map { |i| :"f#{i}" }
      descriptor = descriptor_with_attribute_names(names)
      generated = Panko::CodeGen.compile(descriptor, output: :hash).new(descriptor: descriptor)
      record = names.each_with_object({}) { |n, h| h[n.to_s] = n.to_s }
      output = generated.serialize_one(record, filters: {except: [:f1]})
      expect(output).not_to have_key("f1")
      expect(output["f2"]).to eq("f2")
      expect(output["f70"]).to eq("f70")
    end

    it "serializes a wide (> 62 fields and > 16 words) Descriptor with no filters via Filter::None" do
      [65, 1020].each do |count|
        names = (1..count).map { |i| :"f#{i}" }
        descriptor = descriptor_with_attribute_names(names)
        record = names.each_with_object({}) { |n, h| h[n.to_s] = n.to_s }

        json_gen = Panko::CodeGen.compile(descriptor, output: :json).new(descriptor: descriptor)
        expect(Oj.load(json_gen.serialize_one(record))).to eq(record)

        hash_gen = Panko::CodeGen.compile(descriptor, output: :hash).new(descriptor: descriptor)
        expect(hash_gen.serialize_one(record)).to eq(record)
      end
    end

    it "serializes a wide (> 62 fields) nested child Association both unfiltered and filtered" do
      child_names = (1..65).map { |i| :"c#{i}" }
      child_desc = Panko::CodeGen::Descriptor.new(
        name: "FilterEndToEndWideChild",
        model: nil,
        parent_class: Fixtures::BaseSerializer,
        attributes: child_names.map { |n| Panko::CodeGen::Attribute.new(name: n, source: n) },
        method_attributes: [],
        associations: []
      )
      parent_desc = Panko::CodeGen::Descriptor.new(
        name: "FilterEndToEndWideParent",
        model: nil,
        parent_class: Fixtures::BaseSerializer,
        attributes: [Panko::CodeGen::Attribute.new(name: :id, source: :id)],
        method_attributes: [],
        associations: [
          Panko::CodeGen::Association.new(name: :child, kind: :has_one, descriptor: child_desc),
          Panko::CodeGen::Association.new(name: :children, kind: :has_many, descriptor: child_desc)
        ]
      )
      child_record = child_names.each_with_object({}) { |n, h| h[n.to_s] = n.to_s }
      record = {"id" => 1, "child" => child_record, "children" => [child_record]}

      %i[json hash].each do |mode|
        gen = Panko::CodeGen.compile(parent_desc, output: mode).new(descriptor: parent_desc)

        unfiltered = gen.serialize_one(record)
        unfiltered = Oj.load(unfiltered) if mode == :json
        expect(unfiltered).to eq(record)

        filtered = gen.serialize_one(
          record,
          filters: {only: [:id, :child, :children], child: {only: [:c1, :c65]}, children: {except: [:c1]}}
        )
        filtered = Oj.load(filtered) if mode == :json
        expect(filtered["id"]).to eq(1)
        expect(filtered["child"]).to eq("c1" => "c1", "c65" => "c65")
        expect(filtered["children"].first.size).to eq(64)
        expect(filtered["children"].first).not_to have_key("c1")
        expect(filtered["children"].first["c65"]).to eq("c65")
      end
    end
  end
end
