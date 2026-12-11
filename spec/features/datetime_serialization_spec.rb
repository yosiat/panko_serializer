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

  context "with multiple datetime columns and mixed fractional precisions" do
    before do
      Temping.create(:event_log) do
        with_columns do |t|
          t.string :name
          t.datetime :occurred_at
          t.datetime :processed_at
          t.datetime :settled_at
        end
      end
    end

    let(:multi_serializer) do
      stub_const("MultiDatetimeSerializer", Class.new(Panko::Serializer) do
        attributes :name, :occurred_at, :processed_at, :settled_at
      end)
    end

    let(:records) do
      r1 = EventLog.create!(name: "a")
      r2 = EventLog.create!(name: "b")
      EventLog.where(id: r1.id).update_all(
        occurred_at: "2026-07-10 12:34:56.789",
        processed_at: "2026-07-10 12:34:56.5",
        settled_at: "2026-07-10 12:34:56"
      )
      EventLog.where(id: r2.id).update_all(
        occurred_at: "2026-07-10 01:02:03.123456",
        processed_at: "2026-07-10 01:02:03",
        settled_at: nil
      )
      [r1.reload, r2.reload]
    end

    it "formats each column and record accurately without leaking scratch buffer digits" do
      json = Panko::ArraySerializer.new(records, each_serializer: multi_serializer).to_json
      expect(Oj.load(json)).to eq([
        {
          "name" => "a",
          "occurred_at" => "2026-07-10T12:34:56.789Z",
          "processed_at" => "2026-07-10T12:34:56.500Z",
          "settled_at" => "2026-07-10T12:34:56.000Z"
        },
        {
          "name" => "b",
          "occurred_at" => "2026-07-10T01:02:03.123Z",
          "processed_at" => "2026-07-10T01:02:03.000Z",
          "settled_at" => nil
        }
      ])

      Panko::Config.auto_specialization.enabled = false
      generic_multi = stub_const("GenericMultiDatetimeSerializer", Class.new(Panko::Serializer) do
        attributes :name, :occurred_at, :processed_at, :settled_at
      end)
      expect(json).to eq(Panko::ArraySerializer.new(records, each_serializer: generic_multi).to_json)
    end

    it "allocates zero objects per datetime column in JSON mode" do
      one_col = stub_const("OneDatetimeSerializer", Class.new(Panko::Serializer) do
        attributes :name, :occurred_at
      end)
      batch = Array.new(20) { records }.flatten

      one_runner = Panko::ArraySerializer.new(batch, each_serializer: one_col)
      multi_runner = Panko::ArraySerializer.new(batch, each_serializer: multi_serializer)
      3.times do
        one_runner.to_json
        multi_runner.to_json
      end

      before_one = GC.stat(:total_allocated_objects)
      one_runner.to_json
      one_allocs = GC.stat(:total_allocated_objects) - before_one

      before_multi = GC.stat(:total_allocated_objects)
      multi_runner.to_json
      multi_allocs = GC.stat(:total_allocated_objects) - before_multi

      expect(multi_allocs).to eq(one_allocs)
    end
  end
end
