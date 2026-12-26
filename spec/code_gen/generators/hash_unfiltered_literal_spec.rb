# frozen_string_literal: true

require "spec_helper"
require "panko/code_gen"
require "shallow_generic"
require "shallow_specialized"
require "nested_composition"
require "sti_specialized"
require "recursive_self"
require "recursive_mutual"
require "scope_threading"
require "parent_class_specialized"
require "parent_class_generic"

RSpec.describe "HashSink unfiltered Hash literal emit" do
  let(:generator) { Panko::CodeGen::Generator }
  let(:default_config) { Panko::CodeGen::Config.new }

  def attr(name, source = name)
    Panko::CodeGen::Attribute.new(name: name, source: source)
  end

  def method_attr(name, body)
    Panko::CodeGen::MethodAttribute.new(name: name, body: body)
  end

  def assoc(name, kind:, descriptor:, source: name, if_guard: nil, variants: [])
    Panko::CodeGen::Association.new(
      name: name,
      kind: kind,
      descriptor: descriptor,
      source: source,
      if: if_guard,
      variants: variants
    )
  end

  def build_descriptor(name, model: nil, attributes: [], associations: [], method_attributes: [])
    Panko::CodeGen::Descriptor.new(
      name: name,
      model: model,
      parent_class: Fixtures::BaseSerializer,
      attributes: attributes,
      method_attributes: method_attributes,
      associations: associations
    )
  end

  def compile_instance(descriptor, config: default_config, output: :hash)
    Panko::CodeGen.compile(descriptor, output: output, config: config).new(descriptor: descriptor)
  end

  describe "all-unconditional literal emit" do
    let(:author_descriptor) { build_descriptor("LiteralAuthorSerializer", attributes: [attr(:id), attr(:name)]) }
    let(:tag_descriptor) { build_descriptor("LiteralTagSerializer", attributes: [attr(:name)]) }
    let(:post_descriptor) do
      build_descriptor(
        "LiteralPostSerializer",
        attributes: [attr(:id), attr(:title)],
        associations: [
          assoc(:author, kind: :has_one, descriptor: author_descriptor),
          assoc(:tags, kind: :has_many, descriptor: tag_descriptor)
        ]
      )
    end

    it "emits a bare Hash literal without result = {} or filters.drops?" do
      source = generator.emit(post_descriptor, output: :hash, config: default_config)
      unfiltered_body = source.split("def _to_hash_unfiltered(record, context, scope)").last

      expect(unfiltered_body).not_to include("result = ")
      expect(unfiltered_body).not_to include("filters.drops?")
      expect(unfiltered_body).not_to include("child_filter")
      expect(unfiltered_body).to include('((value = record["author"]).nil? ? nil : @child_0._to_hash_unfiltered(value, context, scope))')
      expect(unfiltered_body).to include('record["tags"]&.map { |element| @child_1._to_hash_unfiltered(element, context, scope) }')
    end

    it "does not alter JsonSink output" do
      json_source = generator.emit(post_descriptor, output: :json, config: default_config)
      expect(json_source).not_to include("unfiltered")
    end

    it "serializes attributes, nil/non-nil has_one, and has_many identically to the filtered path" do
      instance = compile_instance(post_descriptor)
      record_with_author = {
        "id" => 1,
        "title" => "Hello",
        "author" => {"id" => 7, "name" => "Ada"},
        "tags" => [{"name" => "ruby"}, {"name" => "perf"}]
      }
      record_without_author = {"id" => 2, "title" => "Solo", "author" => nil, "tags" => []}

      expect(instance.serialize_one(record_with_author)).to eq(
        "id" => 1,
        "title" => "Hello",
        "author" => {"id" => 7, "name" => "Ada"},
        "tags" => [{"name" => "ruby"}, {"name" => "perf"}]
      )
      expect(instance.serialize_one(record_without_author, filters: {})).to eq(
        "id" => 2,
        "title" => "Solo",
        "author" => nil,
        "tags" => []
      )
      expect(instance.serialize_many([record_with_author, record_without_author])).to eq([
        {
          "id" => 1,
          "title" => "Hello",
          "author" => {"id" => 7, "name" => "Ada"},
          "tags" => [{"name" => "ruby"}, {"name" => "perf"}]
        },
        {
          "id" => 2,
          "title" => "Solo",
          "author" => nil,
          "tags" => []
        }
      ])
    end
  end

  describe "empty 0-field descriptor" do
    let(:empty_descriptor) { build_descriptor("EmptyLiteralSerializer") }

    it "emits {} and returns a fresh mutable Hash on every call" do
      source = generator.emit(empty_descriptor, output: :hash, config: default_config)
      unfiltered_body = source.split("def _to_hash_unfiltered(record, context, scope)").last
      expect(unfiltered_body).to include("      {}\n")
      expect(unfiltered_body).not_to include("result = ")

      instance = compile_instance(empty_descriptor)
      first = instance.serialize_one({})
      second = instance.serialize_one(Object.new)
      expect(first).to eq({})
      expect(first).not_to be_frozen
      expect(first).not_to equal(second)
    end
  end

  describe "mixed literal prefix and trailing fields" do
    let(:child_descriptor) { build_descriptor("MixedPrefixChildSerializer", attributes: [attr(:id)]) }

    it "handles method attributes including SKIP omission" do
      descriptor = build_descriptor(
        "TrailingMethodAttrsSerializer",
        attributes: [attr(:id)],
        method_attributes: [
          method_attr(:keep, ->(record) { record["name"].upcase }),
          method_attr(:maybe_skip, ->(record) { record["skip"] ? Panko::CodeGen::SKIP : "kept" })
        ]
      )
      instance = compile_instance(descriptor)

      skipped = instance.serialize_one({"id" => 1, "name" => "ada", "skip" => true})
      expect(skipped).to eq("id" => 1, "keep" => "ADA")
      expect(skipped.key?("maybe_skip")).to be(false)

      kept = instance.serialize_one({"id" => 2, "name" => "bob", "skip" => false})
      expect(kept).to eq("id" => 2, "keep" => "BOB", "maybe_skip" => "kept")
    end

    it "puts method attributes in the literal when there are no other fields" do
      descriptor = build_descriptor(
        "EmptyPrefixTrailingMethodSerializer",
        method_attributes: [method_attr(:only_method, ->(record) { record["skip"] ? Panko::CodeGen::SKIP : 42 })]
      )
      source = generator.emit(descriptor, output: :hash, config: default_config)
      unfiltered_body = source.split("def _to_hash_unfiltered(record, context, scope)").last
      expect(unfiltered_body).to include('"only_method" => ')
      expect(unfiltered_body).not_to include("result[")

      instance = compile_instance(descriptor)
      expect(instance.serialize_one({"skip" => true})).to eq({})
      expect(instance.serialize_one({"skip" => false})).to eq("only_method" => 42)
    end

    it "keeps the order of the remaining keys when a method attribute between them returns SKIP" do
      descriptor = build_descriptor(
        "SkipOrderSerializer",
        attributes: [attr(:id)],
        associations: [assoc(:author, kind: :has_one, descriptor: child_descriptor)],
        method_attributes: [
          method_attr(:first, -> { 1 }),
          method_attr(:hidden, -> { Panko::CodeGen::SKIP }),
          method_attr(:empty, -> {}),
          method_attr(:last, -> { 2 })
        ]
      )

      result = compile_instance(descriptor).serialize_one({"id" => 7, "author" => {"id" => 9}})
      expect(result.to_a).to eq([["id", 7], ["author", {"id" => 9}], ["first", 1], ["empty", nil], ["last", 2]])
    end

    it "writes method attributes after the literal when a conditional association trails it" do
      descriptor = build_descriptor(
        "MethodAfterIfAssocSerializer",
        attributes: [attr(:id)],
        associations: [assoc(:author, kind: :has_one, descriptor: child_descriptor, if_guard: -> { true })],
        method_attributes: [
          method_attr(:hidden, -> { Panko::CodeGen::SKIP }),
          method_attr(:last, -> { 2 })
        ]
      )

      result = compile_instance(descriptor).serialize_one({"id" => 7, "author" => {"id" => 9}})
      expect(result.to_a).to eq([["id", 7], ["author", {"id" => 9}], ["last", 2]])
    end

    it "handles trailing if: associations without invoking child on falsy guard" do
      descriptor = build_descriptor(
        "TrailingIfAssocSerializer",
        attributes: [attr(:id)],
        associations: [
          assoc(:secret, kind: :has_one, descriptor: child_descriptor, if_guard: ->(record) { record["visible"] })
        ]
      )
      instance = compile_instance(descriptor)

      hidden = instance.serialize_one({"id" => 1, "visible" => false, "secret" => {"id" => 99}})
      expect(hidden).to eq("id" => 1)

      shown = instance.serialize_one({"id" => 1, "visible" => true, "secret" => {"id" => 99}})
      expect(shown).to eq("id" => 1, "secret" => {"id" => 99})
    end

    it "handles null_for_missing_has_one: false in trailing fields" do
      config = Panko::CodeGen::Config.new(null_for_missing_has_one: false)
      descriptor = build_descriptor(
        "TrailingHasOneOmitSerializer",
        attributes: [attr(:id)],
        associations: [assoc(:author, kind: :has_one, descriptor: child_descriptor)]
      )
      instance = compile_instance(descriptor, config: config)

      expect(instance.serialize_one({"id" => 1, "author" => nil})).to eq("id" => 1)
      expect(instance.serialize_one({"id" => 1, "author" => {"id" => 7}})).to eq("id" => 1, "author" => {"id" => 7})
    end

    it "preserves exact key insertion order when a non-qualifying association precedes an unconditional one" do
      descriptor = build_descriptor(
        "KeyOrderPreservationSerializer",
        attributes: [attr(:id)],
        associations: [
          assoc(:first, kind: :has_one, descriptor: child_descriptor),
          assoc(:gated, kind: :has_one, descriptor: child_descriptor, if_guard: ->(r) { r["show_gated"] }),
          assoc(:trailing_unconditional, kind: :has_many, descriptor: child_descriptor)
        ],
        method_attributes: [
          method_attr(:computed, -> { "done" })
        ]
      )
      source = generator.emit(descriptor, output: :hash, config: default_config)
      unfiltered_body = source.split("def _to_hash_unfiltered(record, context, scope)").last
      prefix_section = unfiltered_body.split("if @cb_if_1.call").first
      expect(prefix_section).not_to include('"trailing_unconditional"')

      instance = compile_instance(descriptor)
      result = instance.serialize_one(
        {
          "id" => 1,
          "show_gated" => true,
          "first" => {"id" => 10},
          "gated" => {"id" => 20},
          "trailing_unconditional" => [{"id" => 30}]
        }
      )
      expect(result.keys).to eq(%w[id first gated trailing_unconditional computed])
    end

    it "handles trailing variants associations in both has_one and has_many" do
      post_variant = build_descriptor("VariantPostChildSerializer", model: PlainPost, attributes: [attr(:id), attr(:title)])
      note_variant = build_descriptor("VariantNoteChildSerializer", model: PlainNote, attributes: [attr(:id), attr(:metadata)])
      base_child = build_descriptor("VariantBaseChildSerializer", attributes: [attr(:id)])

      descriptor = build_descriptor(
        "TrailingVariantsUnfilteredSerializer",
        attributes: [attr(:id)],
        associations: [
          assoc(:featured, kind: :has_one, descriptor: base_child, variants: [post_variant, note_variant]),
          assoc(:items, kind: :has_many, descriptor: base_child, variants: [post_variant, note_variant])
        ]
      )

      post = PlainPost.create!(title: "Post Title")
      note = PlainNote.create!(metadata: "Note Meta")
      other = {"id" => 0, "title" => "ignored"}
      record = {"id" => 9, "featured" => note, "items" => [post, note, other]}

      instance = compile_instance(descriptor)
      expect(instance.serialize_one(record)).to eq(
        "id" => 9,
        "featured" => {"id" => note.id, "metadata" => "Note Meta"},
        "items" => [
          {"id" => post.id, "title" => "Post Title"},
          {"id" => note.id, "metadata" => "Note Meta"},
          {"id" => 0}
        ]
      )
    end
  end

  describe "config options" do
    let(:child_descriptor) { build_descriptor("ConfigChildSerializer", attributes: [attr(:id)]) }

    it "emits Symbol keys for hash_output_key_type: :symbol across literal prefix and trailing fields" do
      config = Panko::CodeGen::Config.new(hash_output_key_type: :symbol)
      descriptor = build_descriptor(
        "SymbolKeyLiteralSerializer",
        attributes: [attr(:id)],
        associations: [assoc(:author, kind: :has_one, descriptor: child_descriptor)],
        method_attributes: [method_attr(:label, -> { "ok" })]
      )
      instance = compile_instance(descriptor, config: config)
      expect(instance.serialize_one({"id" => 1, "author" => {"id" => 2}})).to eq(
        id: 1,
        author: {id: 2},
        label: "ok"
      )
    end

    it "omits nil attributes under omit_nil_attributes and keeps later keys in order" do
      config = Panko::CodeGen::Config.new(omit_nil_attributes: true)
      descriptor = build_descriptor(
        "OmitNilLiteralSerializer",
        attributes: [attr(:id), attr(:name), attr(:flag)],
        associations: [assoc(:tags, kind: :has_many, descriptor: child_descriptor)],
        method_attributes: [method_attr(:label, -> {})]
      )
      instance = compile_instance(descriptor, config: config)
      out = instance.serialize_one({"id" => 1, "name" => nil, "flag" => false, "tags" => [{"id" => 2}]})
      expect(out).to eq("id" => 1, "flag" => false, "tags" => [{"id" => 2}], "label" => nil)
      expect(out.keys).to eq(%w[id flag tags label])
    end

    it "handles supports_root_key: true for unfiltered serialize_one and serialize_many, and validates root_key" do
      config = Panko::CodeGen::Config.new(supports_root_key: true)
      descriptor = build_descriptor("RootKeyLiteralSerializer", attributes: [attr(:id), attr(:title)])
      instance = compile_instance(descriptor, config: config)

      expect(instance.serialize_one({"id" => 1, "title" => "a"}, root_key: "post")).to eq(
        "post" => {"id" => 1, "title" => "a"}
      )
      expect(instance.serialize_one({"id" => 1, "title" => "a"})).to eq("id" => 1, "title" => "a")
      expect(instance.serialize_many([{"id" => 1, "title" => "a"}], root_key: "posts")).to eq(
        "posts" => [{"id" => 1, "title" => "a"}]
      )
      expect {
        instance.serialize_one({"id" => 1, "title" => "a"}, root_key: "")
      }.to raise_error(ArgumentError, /root_key/)
      expect {
        instance.serialize_many([{"id" => 1, "title" => "a"}], root_key: :posts)
      }.to raise_error(ArgumentError, /root_key/)
    end
  end

  describe "guarded_model: true fallback" do
    let(:config) { Panko::CodeGen::Config.new(guarded_model: true) }
    let(:author_descriptor) { build_descriptor("GuardedLiteralAuthorSerializer", attributes: [attr(:id)]) }
    let(:descriptor) do
      build_descriptor(
        "GuardedLiteralPostSerializer",
        model: Post,
        attributes: [attr(:id), attr(:title)],
        associations: [assoc(:author, kind: :has_one, descriptor: author_descriptor)]
      )
    end

    it "delegates non-matching records in _to_hash_unfiltered to _generic_to_hash with Filter::None" do
      instance = compile_instance(descriptor, config: config)
      author = Author.create!(name: "Ada")
      ar_post = Post.create!(title: "ar", author: author)
      hash_post = {"id" => 2, "title" => "Hash", "author" => {"id" => 20}}
      poro_post = Struct.new(:id, :title, :author).new(3, "PORO", {"id" => 30})

      expect(instance.serialize_many([ar_post, hash_post, poro_post])).to eq([
        {"id" => ar_post.id, "title" => "AR", "author" => {"id" => author.id}},
        {"id" => 2, "title" => "Hash", "author" => {"id" => 20}},
        {"id" => 3, "title" => "PORO", "author" => {"id" => 30}}
      ])
    end
  end

  describe "above-threshold FUSED_DISPATCH_MAX_FIELDS split" do
    let(:field_count) { Panko::CodeGen::Generators::RecordAccess::Generic::FUSED_DISPATCH_MAX_FIELDS + 1 }
    let(:descriptor) do
      build_descriptor(
        "AboveThresholdLiteralSerializer",
        attributes: (1..field_count).map { |i| attr(:"f_#{i}") },
        method_attributes: [method_attr(:extra, -> { "ok" })]
      )
    end

    it "serializes both Hash and Object records through _to_hash_unfiltered_hash and _to_hash_unfiltered_object" do
      instance = compile_instance(descriptor)
      hash_record = (1..field_count).each_with_object({}) { |i, h| h["f_#{i}"] = i }
      struct_class = Struct.new(*(1..field_count).map { |i| :"f_#{i}" })
      object_record = struct_class.new(*(1..field_count).to_a)

      hash_out = instance.serialize_one(hash_record)
      object_out = instance.serialize_one(object_record)

      expect(hash_out.size).to eq(field_count + 1)
      expect(hash_out["f_1"]).to eq(1)
      expect(hash_out["f_#{field_count}"]).to eq(field_count)
      expect(hash_out["extra"]).to eq("ok")
      expect(object_out).to eq(hash_out)
    end
  end

  describe "datetime column in literal prefix" do
    before do
      ActiveRecord::Base.connection.create_table(:literal_events, force: true) do |t|
        t.string :name
        t.datetime :happened_at
      end
      event_model = Class.new(ActiveRecord::Base) do
        self.table_name = "literal_events"
      end
      stub_const("LiteralEvent", event_model)
    end

    after do
      ActiveRecord::Base.connection.drop_table(:literal_events, if_exists: true)
    end

    it "formats stored DB datetime strings, dirty Time objects, and nil columns in the Hash literal" do
      descriptor = build_descriptor(
        "LiteralEventSerializer",
        model: LiteralEvent,
        attributes: [attr(:id), attr(:name), attr(:happened_at)]
      )
      source = generator.emit(descriptor, output: :hash, config: default_config)
      unfiltered_body = source.split("def _to_hash_unfiltered(record, context, scope)").last

      expect(unfiltered_body).to include("Panko::CodeGen::DateTimeFormat.format_raw(record.__send__(:attribute_before_type_cast, \"happened_at\"))")
      expect(unfiltered_body).to include("Panko::CodeGen.cast_datetime(record._read_attribute(\"happened_at\"))")

      instance = compile_instance(descriptor)
      saved_time = Time.utc(2026, 7, 10, 12, 34, 56, 789_000)
      saved = LiteralEvent.create!(name: "launch", happened_at: saved_time).reload
      dirty_time = Time.utc(2030, 1, 2, 3, 4, 5)
      dirty = LiteralEvent.new(name: "draft", happened_at: dirty_time)
      nil_event = LiteralEvent.new(name: "tbd", happened_at: nil)

      expect(instance.serialize_one(saved)).to eq(
        "id" => saved.id,
        "name" => "launch",
        "happened_at" => saved_time.as_json
      )
      expect(instance.serialize_one(dirty)).to eq(
        "id" => nil,
        "name" => "draft",
        "happened_at" => dirty_time.as_json
      )
      expect(instance.serialize_one(nil_event)).to eq(
        "id" => nil,
        "name" => "tbd",
        "happened_at" => nil
      )
    end
  end

  describe "shallow-filtered parent jumping to unfiltered child" do
    let(:child_descriptor) { build_descriptor("JumpChildSerializer", attributes: [attr(:id), attr(:name)]) }

    it "calls _to_hash_unfiltered on unfiltered child subtrees across has_one default, has_one omit, has_many, and variants" do
      variant_post = build_descriptor("JumpVariantPostSerializer", model: PlainPost, attributes: [attr(:id), attr(:title)])
      parent_descriptor = build_descriptor(
        "JumpParentSerializer",
        attributes: [attr(:id), attr(:secret)],
        associations: [
          assoc(:one_default, kind: :has_one, descriptor: child_descriptor),
          assoc(:many_plain, kind: :has_many, descriptor: child_descriptor),
          assoc(:many_variant, kind: :has_many, descriptor: child_descriptor, variants: [variant_post])
        ]
      )
      omit_parent_descriptor = build_descriptor(
        "JumpOmitParentSerializer",
        attributes: [attr(:id)],
        associations: [
          assoc(:one_omit, kind: :has_one, descriptor: child_descriptor),
          assoc(:one_omit_variant, kind: :has_one, descriptor: child_descriptor, variants: [variant_post])
        ]
      )

      source = generator.emit(parent_descriptor, output: :hash, config: default_config)
      expect(source).to include("if child_filter.equal?(Panko::CodeGen::Filter::None)")

      post = PlainPost.create!(title: "V")
      record = {
        "id" => 1,
        "secret" => "hidden",
        "one_default" => {"id" => 2, "name" => "a"},
        "many_plain" => [{"id" => 3, "name" => "b"}],
        "many_variant" => [post, {"id" => 4, "name" => "c"}]
      }
      instance = compile_instance(parent_descriptor)
      expect(instance.serialize_one(record, filters: {except: [:secret]})).to eq(
        "id" => 1,
        "one_default" => {"id" => 2, "name" => "a"},
        "many_plain" => [{"id" => 3, "name" => "b"}],
        "many_variant" => [{"id" => post.id, "title" => "V"}, {"id" => 4, "name" => "c"}]
      )

      omit_config = Panko::CodeGen::Config.new(null_for_missing_has_one: false)
      omit_instance = compile_instance(omit_parent_descriptor, config: omit_config)
      expect(
        omit_instance.serialize_one(
          {"id" => 1, "one_omit" => {"id" => 5, "name" => "d"}, "one_omit_variant" => post},
          filters: {only: [:one_omit, :one_omit_variant]}
        )
      ).to eq(
        "one_omit" => {"id" => 5, "name" => "d"},
        "one_omit_variant" => {"id" => post.id, "title" => "V"}
      )
      expect(
        omit_instance.serialize_one(
          {"id" => 1, "one_omit" => nil, "one_omit_variant" => nil},
          filters: {only: [:one_omit, :one_omit_variant]}
        )
      ).to eq({})
    end

    it "handles self and mutual recursion with shallow parent filters" do
      self_instance = compile_instance(Fixtures::RecursiveSelf::DESCRIPTOR)
      self_record = {
        "id" => 1,
        "body" => "root",
        "replies" => [{"id" => 2, "body" => "child", "replies" => []}]
      }
      expect(self_instance.serialize_one(self_record, filters: {only: [:id, :replies]})).to eq(
        "id" => 1,
        "replies" => [{"id" => 2, "body" => "child", "replies" => []}]
      )

      mutual_instance = compile_instance(Fixtures::RecursiveMutual::DESCRIPTOR)
      mutual_record = Fixtures::RecursiveMutual.sanity_record
      expect(mutual_instance.serialize_one(mutual_record, filters: {only: [:items]})).to eq(
        "items" => mutual_instance.serialize_one(mutual_record)["items"]
      )
    end
  end

  describe "invalid non-empty filters" do
    let(:author_descriptor) { build_descriptor("InvalidFilterAuthorSerializer", attributes: [attr(:id), attr(:name)]) }
    let(:descriptor) do
      build_descriptor(
        "InvalidFilterPostSerializer",
        attributes: [attr(:id), attr(:title)],
        associations: [assoc(:author, kind: :has_one, descriptor: author_descriptor)]
      )
    end

    it "still raises ArgumentError for co-supplied only/except on serialize_one and serialize_many" do
      instance = compile_instance(descriptor)
      record = {"id" => 1, "title" => "hi", "author" => {"id" => 2, "name" => "Ada"}}

      expect {
        instance.serialize_one(record, filters: {only: [:id], except: [:title]})
      }.to raise_error(ArgumentError, /only.*except/i)

      expect {
        instance.serialize_many([], filters: {author: {only: [:id], except: [:name]}})
      }.to raise_error(ArgumentError, /only.*except/i)
    end
  end

  describe "parity and key insertion order vs _to_hash(..., Filter::None)" do
    def assert_same_hash_and_key_order(actual, expected)
      expect(actual).to eq(expected)
      case actual
      when Hash
        expect(actual.keys).to eq(expected.keys)
        actual.each_key { |k| assert_same_hash_and_key_order(actual[k], expected[k]) }
      when Array
        actual.zip(expected).each { |a, e| assert_same_hash_and_key_order(a, e) }
      end
    end

    [
      Fixtures::ShallowGeneric,
      Fixtures::ShallowSpecialized,
      Fixtures::NestedComposition,
      Fixtures::StiSpecialized,
      Fixtures::RecursiveSelf,
      Fixtures::RecursiveMutual,
      Fixtures::ScopeThreading,
      Fixtures::ParentClassSpecialized,
      Fixtures::ParentClassGeneric
    ].each do |fixture|
      it "matches value and recursive key insertion order for #{fixture.name}" do
        descriptor = fixture::DESCRIPTOR
        record = fixture.sanity_record
        context = fixture.respond_to?(:sanity_context) ? fixture.sanity_context : nil
        scope = fixture.respond_to?(:sanity_scope) ? fixture.sanity_scope : nil

        configs = [
          fixture::CONFIG,
          fixture::CONFIG.with(null_for_missing_has_one: false),
          fixture::CONFIG.with(hash_output_key_type: :symbol),
          fixture::CONFIG.with(omit_nil_attributes: true)
        ]
        configs << fixture::CONFIG.with(guarded_model: true) if descriptor.model

        configs.each do |config|
          generated_class = Panko::CodeGen.compile(descriptor, output: :hash, config: config)
          unfiltered_out = generated_class.new(descriptor: descriptor)
            .serialize_one(record, context: context, scope: scope)
          filtered_out = generated_class.new(descriptor: descriptor)
            ._to_hash(record, context, scope, Panko::CodeGen::Filter::None)

          assert_same_hash_and_key_order(unfiltered_out, filtered_out)
        end
      end
    end
  end
end
