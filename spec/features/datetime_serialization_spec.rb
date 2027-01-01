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

  describe "time-zone-aware columns" do
    let(:stored) { "2026-01-01 00:00:00" }
    let(:jerusalem) { "2026-01-01T02:00:00.000+02:00" }
    let(:utc) { "2026-01-01T00:00:00.000Z" }

    around do |example|
      original_aware = ActiveRecord::Base.time_zone_aware_attributes
      ActiveRecord::Base.time_zone_aware_attributes = true
      Time.use_zone("Asia/Jerusalem") { example.run }
    ensure
      ActiveRecord::Base.time_zone_aware_attributes = original_aware
    end

    before do
      Temping.create(:event) do
        with_columns do |t|
          t.string :name
          t.datetime :happened_at
          t.references :parent
        end
        has_one :child, class_name: "Event", foreign_key: :parent_id
        has_many :children, class_name: "Event", foreign_key: :parent_id
      end

      stub_const("ZonedEventSerializer", Class.new(Panko::Serializer) do
        attributes :name, :happened_at
      end)
    end

    def create_event(**attributes)
      event = Event.create!(name: "launch", **attributes)
      Event.where(id: event.id).update_all(["happened_at = ?", stored])
      Event.find(event.id)
    end

    def happened_at_outputs(record, **options)
      [
        ZonedEventSerializer.new(**options).serialize(record).fetch("happened_at"),
        Oj.load(ZonedEventSerializer.new(**options).serialize_to_json(record)).fetch("happened_at")
      ]
    end

    it "writes the value in Time.zone, like the attribute reader" do
      event = create_event

      expect(event.happened_at.as_json).to eq(jerusalem)
      expect(happened_at_outputs(create_event)).to all(eq(jerusalem))
    end

    it "writes the value in Time.zone when filters are given" do
      expect(happened_at_outputs(create_event, only: [:happened_at])).to all(eq(jerusalem))
    end

    it "writes the value in Time.zone when omit_nil_attributes is on" do
      original = Panko::Config.omit_nil_attributes
      Panko::Config.omit_nil_attributes = true

      expect(happened_at_outputs(create_event)).to all(eq(jerusalem))
    ensure
      Panko::Config.omit_nil_attributes = original
    end

    it "writes the value in Time.zone for has_one and has_many children" do
      stub_const("ZonedParentSerializer", Class.new(Panko::Serializer) do
        attributes :happened_at
        has_one :child, serializer: ZonedEventSerializer
        has_many :children, serializer: ZonedEventSerializer
      end)
      parent = create_event
      create_event(parent_id: parent.id)
      child = {"name" => "launch", "happened_at" => jerusalem}

      expect(parent).to serialized_as(
        ZonedParentSerializer,
        "happened_at" => jerusalem, "child" => child, "children" => [child]
      )
      expect(Event.find(parent.id)).to serialized_as(
        -> { ZonedParentSerializer.new(only: {child: [:happened_at], children: [:happened_at]}) },
        "happened_at" => jerusalem,
        "child" => {"happened_at" => jerusalem},
        "children" => [{"happened_at" => jerusalem}]
      )
    end

    it "follows Time.zone as it changes between calls" do
      ["Asia/Jerusalem", "UTC", "Etc/UTC", "Etc/GMT", "London", "America/New_York", nil].each do |zone|
        Time.use_zone(zone) do
          expected = create_event.happened_at.as_json

          expect(happened_at_outputs(create_event)).to all(eq(expected)), "zone #{zone.inspect}"
        end
      end
    end

    it "writes a child in Time.zone when the parent has no datetime" do
      stub_const("ZonedPlainParentSerializer", Class.new(Panko::Serializer) do
        attributes :name
        has_many :children, serializer: ZonedEventSerializer
      end)
      parent = create_event
      create_event(parent_id: parent.id)

      expect(parent).to serialized_as(
        ZonedPlainParentSerializer,
        "name" => "launch", "children" => [{"name" => "launch", "happened_at" => jerusalem}]
      )
    end

    it "writes arrays and responses in Time.zone" do
      events = [create_event, create_event]
      array = Panko::ArraySerializer.new(events, each_serializer: ZonedEventSerializer)
      expected = [{"name" => "launch", "happened_at" => jerusalem}] * 2

      expect(array.to_a).to eq(expected)
      expect(Oj.load(array.to_json)).to eq(expected)
      expect(Oj.load(Panko::Response.new(events: array).to_json)).to eq("events" => expected)
    end

    it "keeps UTC for the whole array when Time.zone changes in the middle" do
      stub_const("ZoneChangingSerializer", Class.new(Panko::Serializer) do
        attributes :happened_at, :switch

        def switch
          Time.zone = "Asia/Jerusalem"
          nil
        end
      end)
      events = [create_event, create_event]

      Time.use_zone("UTC") do
        output = Panko::ArraySerializer.new(events, each_serializer: ZoneChangingSerializer).to_a
        expect(output.map { |event| event["happened_at"] }).to eq([utc, utc])
      end
    end

    it "reads the zone through a type that wraps the time-zone-aware one" do
      Event.normalizes :happened_at, with: ->(value) { value }

      expect(happened_at_outputs(create_event)).to all(eq(jerusalem))
    end

    it "keeps UTC for a column that opts out of time zone conversion" do
      Event.skip_time_zone_conversion_for_attributes = [:happened_at]
      Event.reset_column_information

      expect(happened_at_outputs(create_event)).to all(eq(utc))
    end

    it "keeps UTC for a type outside time_zone_aware_types" do
      Event.time_zone_aware_types = [:time]
      Event.reset_column_information

      expect(happened_at_outputs(create_event)).to all(eq(utc))
    end
  end
end
