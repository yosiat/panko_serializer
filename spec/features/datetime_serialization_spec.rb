# frozen_string_literal: true

require "spec_helper"

describe "Datetime serialization" do
  let(:name) { "Jane Doe" }
  let(:foo) { Foo.create(name: name).reload }
  let(:expected_created_at) { foo.created_at.as_json }

  before do
    Temping.create(:foo) do
      with_columns do |t|
        t.string :name
        t.string :nickname
        t.timestamps
      end
    end
  end

  around do |example|
    original_enabled = Panko::Config.auto_specialization.enabled
    example.run
  ensure
    Panko::Config.auto_specialization.enabled = original_enabled
  end

  # Auto-specialized on first sight of a Foo, so this covers the specialized datetime fast path
  # (raw-string splice) with no DSL opt-in.
  let(:serializer_class) do
    stub_const("DatetimeFooSerializer", Class.new(Panko::Serializer) do
      attributes :name, :created_at
    end)
  end

  it "renders the ISO-8601 String on the specialized JSON fast path" do
    result = Oj.load(serializer_class.new.serialize_to_json(foo))

    expect(result).to eq("name" => name, "created_at" => expected_created_at)
  end

  it "renders the ISO-8601 String on the specialized hash path" do
    expect(serializer_class.new.serialize(foo))
      .to eq("name" => name, "created_at" => expected_created_at)
  end

  it "produces byte-identical JSON to the generic path" do
    specialized = serializer_class.new.serialize_to_json(foo)

    Panko::Config.auto_specialization.enabled = false
    generic_class = stub_const("DatetimeGenericFooSerializer", Class.new(Panko::Serializer) do
      attributes :name, :created_at
    end)

    expect(specialized).to eq(generic_class.new.serialize_to_json(foo))
  end

  it "falls back to the type-cast read for a dirty (unsaved) datetime" do
    dirty_time = Time.utc(2030, 1, 2, 3, 4, 5)
    unsaved = Foo.new(name: name, created_at: dirty_time)

    result = Oj.load(serializer_class.new.serialize_to_json(unsaved))

    expect(result["created_at"]).to eq(dirty_time.as_json)
    expect(serializer_class.new.serialize(unsaved))
      .to eq("name" => name, "created_at" => dirty_time.as_json)
  end

  it "renders nil for a nil datetime column" do
    unsaved = Foo.new(name: name)

    expect(serializer_class.new.serialize(unsaved))
      .to eq("name" => name, "created_at" => nil)
    expect(Oj.load(serializer_class.new.serialize_to_json(unsaved)))
      .to eq("name" => name, "created_at" => nil)
  end

  it "reads the target of an alias that takes a column's name" do
    Foo.where(id: foo.id).update_all("nickname = 'Janie', updated_at = '2030-01-02 03:04:05'")
    Foo.alias_attribute :created_at, :updated_at
    Foo.alias_attribute :name, :nickname
    foo.reload

    expected = {"name" => "Janie", "created_at" => "2030-01-02T03:04:05.000Z"}
    expect(serializer_class.new.serialize(foo)).to eq(expected)
    expect(Oj.load(serializer_class.new.serialize_to_json(foo))).to eq(expected)
  end

  describe "a String assigned by the user" do
    def expect_typed_output(record)
      typed = record.created_at.as_json

      expect(Oj.load(serializer_class.new.serialize_to_json(record))).to eq("name" => name, "created_at" => typed)
      expect(serializer_class.new.serialize(record)).to eq("name" => name, "created_at" => typed)
      # A filter takes the Hash emit that does not build one literal.
      expect(serializer_class.new(only: [:created_at]).serialize(record)).to eq("created_at" => typed)
      expect(Panko::CodeGen::SerializerCache.specialized?(serializer_class, :json, Foo)).to be(true)
      expect(Panko::CodeGen::SerializerCache.specialized?(serializer_class, :hash, Foo)).to be(true)
    end

    {
      "with an offset" => "2026-07-10 12:34:56 +0200",
      "without a zone" => "2026-07-10 12:34:56",
      "ending in Z" => "2026-07-10T12:34:56Z",
      "with an impossible time" => "2026-07-10 99:99:99",
      "with an impossible time ending in Z" => "2026-07-10T99:99:99Z"
    }.each do |label, string|
      it "writes the typed value for a String #{label}, frozen or not" do
        expect_typed_output(Foo.new(name: name, created_at: string.dup))
        expect_typed_output(Foo.new(name: name, created_at: string.dup.freeze))
      end
    end

    it "keeps the instant of a String with an offset before save, after save and after reload" do
      instant = Time.utc(2026, 7, 10, 10, 34, 56)
      foo.created_at = "2026-07-10 12:34:56 +0200"

      expect(Time.iso8601(serializer_class.new.serialize(foo)["created_at"])).to eq(instant)
      expect_typed_output(foo)

      foo.save!
      expect_typed_output(foo)

      foo.reload
      expect_typed_output(foo)
      expect(serializer_class.new.serialize(foo)["created_at"]).to eq(instant.as_json)
    end
  end
end
