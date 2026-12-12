# frozen_string_literal: true

require "spec_helper"

describe "Date serialization" do
  let(:name) { "Jane Doe" }
  let(:born_on) { Date.new(1990, 5, 14) }
  let(:foo) { Foo.create!(name: name, born_on: born_on).reload }
  let(:expected_born_on) { foo.born_on.as_json }

  before do
    Temping.create(:foo) do
      with_columns do |t|
        t.string :name
        t.date :born_on
      end
    end
  end

  around do |example|
    original_enabled = Panko::Config.auto_specialization.enabled
    example.run
  ensure
    Panko::Config.auto_specialization.enabled = original_enabled
  end

  let(:serializer_class) do
    stub_const("DateFooSerializer", Class.new(Panko::Serializer) do
      attributes :name, :born_on
    end)
  end

  it "renders the ISO-8601 String on the specialized JSON fast path" do
    result = Oj.load(serializer_class.new.serialize_to_json(foo))

    expect(result).to eq("name" => name, "born_on" => expected_born_on)
  end

  it "renders the ISO-8601 String on the specialized hash path" do
    expect(serializer_class.new.serialize(foo))
      .to eq("name" => name, "born_on" => expected_born_on)
  end

  it "produces byte-identical JSON and equal hashes to the generic path" do
    specialized_json = serializer_class.new.serialize_to_json(foo)
    specialized_hash = serializer_class.new.serialize(foo)

    Panko::Config.auto_specialization.enabled = false
    generic_class = stub_const("DateGenericFooSerializer", Class.new(Panko::Serializer) do
      attributes :name, :born_on
    end)

    expect(specialized_json).to eq(generic_class.new.serialize_to_json(foo))
    expect(specialized_hash).to eq(generic_class.new.serialize(foo))
  end

  it "falls back to the type-cast read for a dirty (unsaved) Date" do
    dirty_date = Date.new(2030, 1, 2)
    unsaved = Foo.new(name: name, born_on: dirty_date)

    expect(Oj.load(serializer_class.new.serialize_to_json(unsaved)))
      .to eq("name" => name, "born_on" => dirty_date.as_json)
    expect(serializer_class.new.serialize(unsaved))
      .to eq("name" => name, "born_on" => dirty_date.as_json)
  end

  it "renders nil for a nil date column" do
    unsaved = Foo.new(name: name)

    expect(serializer_class.new.serialize(unsaved))
      .to eq("name" => name, "born_on" => nil)
    expect(Oj.load(serializer_class.new.serialize_to_json(unsaved)))
      .to eq("name" => name, "born_on" => nil)
  end

  it "renders the date on the filtered path" do
    expect(serializer_class.new(only: [:born_on]).serialize(foo)).to eq("born_on" => expected_born_on)
    expect(Oj.load(serializer_class.new(only: [:born_on]).serialize_to_json(foo)))
      .to eq("born_on" => expected_born_on)
  end

  it "omits a nil date column and keeps a set one under omit_nil_attributes" do
    original = Panko::Config.omit_nil_attributes
    Panko::Config.omit_nil_attributes = true
    nil_date = Foo.create!(name: name).reload

    [{}, {only: [:name, :born_on]}].each do |options|
      expect(serializer_class.new(options).serialize(nil_date)).to eq("name" => name)
      expect(Oj.load(serializer_class.new(options).serialize_to_json(nil_date))).to eq("name" => name)
      expect(serializer_class.new(options).serialize(foo)).to eq("name" => name, "born_on" => expected_born_on)
      expect(Oj.load(serializer_class.new(options).serialize_to_json(foo)))
        .to eq("name" => name, "born_on" => expected_born_on)
    end
  ensure
    Panko::Config.omit_nil_attributes = original
  end

  it "keeps a custom date type's deserialize" do
    plus_one_day = Class.new(ActiveRecord::Type::Date) do
      def deserialize(value)
        date = super
        date && date + 1
      end
    end
    custom_model = Class.new(Foo) { attribute :born_on, plus_one_day.new }
    stub_const("CustomDateFoo", custom_model)
    record = CustomDateFoo.find(foo.id)
    expected = (born_on + 1).as_json

    expect(serializer_class.new.serialize(record)).to eq("name" => name, "born_on" => expected)
    expect(Oj.load(serializer_class.new.serialize_to_json(record))).to eq("name" => name, "born_on" => expected)
  end

  it "falls back cleanly for pre-1583 dates and matches generic output" do
    early = Foo.create!(name: name, born_on: Date.new(1500, 3, 15)).reload
    specialized_json = serializer_class.new.serialize_to_json(early)
    specialized_hash = serializer_class.new.serialize(early)

    Panko::Config.auto_specialization.enabled = false
    generic_class = stub_const("EarlyDateGenericFooSerializer", Class.new(Panko::Serializer) do
      attributes :name, :born_on
    end)

    expect(specialized_json).to eq(generic_class.new.serialize_to_json(early))
    expect(specialized_hash).to eq(generic_class.new.serialize(early))
  end

  it "honors a user-overridden date column reader" do
    Temping.create(:overridden_date_foo) do
      with_columns do |t|
        t.string :name
        t.date :born_on
      end

      def born_on
        super + 1
      end
    end

    record = OverriddenDateFoo.create!(name: name, born_on: born_on).reload
    overridden_serializer = stub_const("OverriddenDateFooSerializer", Class.new(Panko::Serializer) do
      attributes :name, :born_on
    end)

    expected = (born_on + 1).as_json
    expect(Oj.load(overridden_serializer.new.serialize_to_json(record)))
      .to eq("name" => name, "born_on" => expected)
    expect(overridden_serializer.new.serialize(record))
      .to eq("name" => name, "born_on" => expected)
  end

  it "disables the fast path when use_standard_json_time_format is false" do
    original = ActiveSupport::JSON::Encoding.use_standard_json_time_format
    ActiveSupport::JSON::Encoding.use_standard_json_time_format = false

    slash_serializer = stub_const("NonStandardDateFooSerializer", Class.new(Panko::Serializer) do
      attributes :name, :born_on
    end)

    expect(Oj.load(slash_serializer.new.serialize_to_json(foo)))
      .to eq("name" => name, "born_on" => "1990/05/14")
    expect(slash_serializer.new.serialize(foo))
      .to eq("name" => name, "born_on" => "1990/05/14")
  ensure
    ActiveSupport::JSON::Encoding.use_standard_json_time_format = original
  end

  describe "zero per-date allocation" do
    before do
      Temping.create(:multi_date_record) do
        with_columns do |t|
          t.string :name
          t.date :d1
          t.date :d2
          t.date :d3
          t.date :d4
        end
      end
    end

    it "allocates zero extra objects per date column in JSON and Hash modes" do
      records = Array.new(20) do |i|
        MultiDateRecord.create!(
          name: "r#{i}",
          d1: Date.new(2020, 1, (i % 28) + 1),
          d2: Date.new(2021, 2, (i % 28) + 1),
          d3: Date.new(2022, 3, (i % 28) + 1),
          d4: Date.new(2023, 4, (i % 28) + 1)
        ).reload
      end

      one_date = stub_const("OneDateRecordSerializer", Class.new(Panko::Serializer) do
        attributes :name, :d1
      end)
      four_dates = stub_const("FourDateRecordSerializer", Class.new(Panko::Serializer) do
        attributes :name, :d1, :d2, :d3, :d4
      end)

      one_runner = Panko::ArraySerializer.new(records, each_serializer: one_date)
      four_runner = Panko::ArraySerializer.new(records, each_serializer: four_dates)
      3.times do
        one_runner.to_json
        four_runner.to_json
        one_runner.to_a
        four_runner.to_a
      end

      before_one_json = GC.stat(:total_allocated_objects)
      one_runner.to_json
      one_json_allocs = GC.stat(:total_allocated_objects) - before_one_json

      before_four_json = GC.stat(:total_allocated_objects)
      four_runner.to_json
      four_json_allocs = GC.stat(:total_allocated_objects) - before_four_json

      expect(four_json_allocs).to eq(one_json_allocs)

      before_one_hash = GC.stat(:total_allocated_objects)
      one_runner.to_a
      one_hash_allocs = GC.stat(:total_allocated_objects) - before_one_hash

      before_four_hash = GC.stat(:total_allocated_objects)
      four_runner.to_a
      four_hash_allocs = GC.stat(:total_allocated_objects) - before_four_hash

      expect(four_hash_allocs).to eq(one_hash_allocs)
    end
  end
end
