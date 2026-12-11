# frozen_string_literal: true

require "spec_helper"
require "panko/code_gen"
require "memory_profiler"

RSpec.describe "Specialized JSON-column emit path" do
  let(:descriptor) do
    Panko::CodeGen::Descriptor.new(
      name: "JsonColumnEmitSpecSerializer",
      model: PlainPost,
      parent_class: Fixtures::BaseSerializer,
      attributes: [
        Panko::CodeGen::Attribute.new(name: :id, source: :id),
        Panko::CodeGen::Attribute.new(name: :metadata, source: :metadata)
      ],
      method_attributes: [],
      associations: []
    )
  end

  def compile_for(mode)
    config = Panko::CodeGen::Config.new(json_column_emit: mode)
    Panko::CodeGen.compile(descriptor, output: :json, config: config).new(descriptor: descriptor)
  end

  describe "generated source - :wire_format" do
    it "contains push_json and Panko::CodeGen.valid_json?" do
      source = Panko::CodeGen::Generator.emit(
        descriptor,
        output: :json,
        config: Panko::CodeGen::Config.new(json_column_emit: :wire_format)
      )
      expect(source).to include('writer.push_json(raw, "metadata")')
      expect(source).to include("if Panko::CodeGen.valid_json?(raw, !raw.frozen? && record.__send__(:attribute_came_from_user?, \"metadata\"))")
      expect(source).not_to include("Oj.sc_parse")
      expect(source).not_to include("JSON_NOOP_PARSER")
    end
  end

  describe "generated source - :html_safe" do
    it "contains push_value (today's shape) and does not contain push_json" do
      source = Panko::CodeGen::Generator.emit(
        descriptor,
        output: :json,
        config: Panko::CodeGen::Config.new(json_column_emit: :html_safe)
      )
      expect(source).to include('writer.push_value(record._read_attribute("metadata"), "metadata")')
      expect(source).not_to include("push_json")
      expect(source).not_to include("valid_json?")
    end
  end

  describe "happy path - saved record with valid JSON bytes" do
    it ":wire_format pushes the stored bytes verbatim through push_json" do
      PlainPost.create!(id: 1, metadata: {"a" => 1, "b" => "x"})
      record = PlainPost.find(1)

      output = compile_for(:wire_format).serialize_one(record)
      expect(output).to eq('{"id":1,"metadata":{"a":1,"b":"x"}}')
    end

    it ":html_safe takes the typecast Hash through push_value" do
      PlainPost.create!(id: 1, metadata: {"a" => 1, "b" => "x"})
      record = PlainPost.find(1)

      output = compile_for(:html_safe).serialize_one(record)
      expect(output).to eq('{"id":1,"metadata":{"a":1,"b":"x"}}')
    end
  end

  describe "aliased Attribute (#name differs from #source)" do
    let(:aliased_descriptor) do
      Panko::CodeGen::Descriptor.new(
        name: "AliasedJsonColumnSerializer",
        model: PlainPost,
        parent_class: Fixtures::BaseSerializer,
        attributes: [
          Panko::CodeGen::Attribute.new(name: :id, source: :id),
          Panko::CodeGen::Attribute.new(name: :extra, source: :metadata)
        ],
        method_attributes: [],
        associations: []
      )
    end

    def compile_aliased(mode)
      config = Panko::CodeGen::Config.new(json_column_emit: mode)
      Panko::CodeGen.compile(aliased_descriptor, output: :json, config: config).new(descriptor: aliased_descriptor)
    end

    it ":wire_format emits the alias name as the JSON key (saved record fast path)" do
      PlainPost.create!(id: 1, metadata: {"a" => 1})
      record = PlainPost.find(1)

      expect(compile_aliased(:wire_format).serialize_one(record))
        .to eq('{"id":1,"extra":{"a":1}}')
    end

    it ":wire_format emits the alias name as the JSON key (slow-path fallback on unsaved Hash)" do
      record = PlainPost.new(id: 1, metadata: {"a" => 1})

      expect(compile_aliased(:wire_format).serialize_one(record))
        .to eq('{"id":1,"extra":{"a":1}}')
    end

    it ":html_safe emits the alias name as the JSON key" do
      PlainPost.create!(id: 1, metadata: {"a" => 1})
      record = PlainPost.find(1)

      expect(compile_aliased(:html_safe).serialize_one(record))
        .to eq('{"id":1,"extra":{"a":1}}')
    end
  end

  describe "malformed JSON in DB" do
    # AR reads malformed JSON as +nil+; +Panko::CodeGen.valid_json?+ rejects the raw bytes, so the
    # fallback +push_value(_read_attribute(...))+ writes +null+.
    it ":wire_format falls through and emits null" do
      PlainPost.create!(id: 1, metadata: {"ok" => true})
      ::ActiveRecord::Base.connection.execute(
        "UPDATE posts SET metadata = '{not json' WHERE id = 1"
      )
      record = PlainPost.find(1)

      output = compile_for(:wire_format).serialize_one(record)
      expect(output).to eq('{"id":1,"metadata":null}')
    end
  end

  describe "Panko::CodeGen.valid_json?" do
    it "accepts valid JSON values" do
      %w[{"a":1} [1,2] "str" 0 -1.5 true false null].each do |raw|
        expect(Panko::CodeGen.valid_json?(raw)).to be(true), "expected #{raw.inspect} to be valid"
      end
    end

    it "rejects non-String values and nil" do
      [nil, 123, {"a" => 1}, []].each do |raw|
        expect(Panko::CodeGen.valid_json?(raw)).to be(false), "expected #{raw.inspect} to be rejected"
      end
    end

    it "rejects empty and whitespace-only strings" do
      ["", " ", "   ", "\n\t", "\r\n"].each do |raw|
        expect(Panko::CodeGen.valid_json?(raw)).to be(false), "expected #{raw.inspect} to be rejected"
      end
    end

    it "rejects leading whitespace" do
      expect(Panko::CodeGen.valid_json?('  {"a":1}')).to be(false)
      expect(Panko::CodeGen.valid_json?("\n{\"a\":1}")).to be(false)
    end

    it "rejects trailing garbage" do
      skip "Requires Oj::Parser(:validate) (Oj >= 3.17.8)" unless defined?(Panko::CodeGen::JSON_VALIDATOR)

      expect(Panko::CodeGen.valid_json?('{"a":1}{"b":2}')).to be(false)
      expect(Panko::CodeGen.valid_json?('{"a":1} extra')).to be(false)
    end

    it "rejects non-standard NaN and Infinity tokens" do
      skip "Requires Oj::Parser(:validate) (Oj >= 3.17.8)" unless defined?(Panko::CodeGen::JSON_VALIDATOR)

      %w[NaN Infinity -Infinity {"a":NaN}].each do |raw|
        expect(Panko::CodeGen.valid_json?(raw)).to be(false), "expected #{raw.inspect} to be rejected"
      end
    end

    it "rejects invalid UTF-8 bytes" do
      expect(Panko::CodeGen.valid_json?("\xFF")).to be(false)
      expect(Panko::CodeGen.valid_json?("\xFF".b)).to be(false)
      if defined?(Panko::CodeGen::JSON_VALIDATOR)
        expect(Panko::CodeGen.valid_json?("{\"a\":\"\xFF\"}")).to be(false)
      end
    end
  end

  describe "JSON nested past Oj::Parser's 1024-level stack" do
    it "is valid and emitted verbatim" do
      raw = "[" * 1100 + "0" + "]" * 1100
      expect(Panko::CodeGen.valid_json?(raw)).to be(true)

      PlainPost.create!(id: 1, metadata: {"ok" => true})
      ::ActiveRecord::Base.connection.execute("UPDATE posts SET metadata = '#{raw}' WHERE id = 1")
      record = PlainPost.find(1)

      expect(compile_for(:wire_format).serialize_one(record)).to eq(%({"id":1,"metadata":#{raw}}))
    end

    it "still rejects malformed deep JSON" do
      expect(Panko::CodeGen.valid_json?("[" * 1100 + "0" + "]" * 1099)).to be(false)
    end
  end

  describe ":wire_format edge cases" do
    def insert_raw_metadata(id, raw_value)
      ::ActiveRecord::Base.connection.exec_insert(
        "INSERT INTO posts (id, metadata) VALUES (?, ?)",
        "InsertRawMetadata",
        [id, raw_value]
      )
    end

    it "emits null for whitespace-only values" do
      insert_raw_metadata(1, "   ")
      insert_raw_metadata(2, "\n\t")

      serializer = compile_for(:wire_format)
      expect(serializer.serialize_one(PlainPost.find(1))).to eq('{"id":1,"metadata":null}')
      expect(serializer.serialize_one(PlainPost.find(2))).to eq('{"id":2,"metadata":null}')
    end

    it "falls back to _read_attribute for leading whitespace" do
      insert_raw_metadata(1, '  {"a":1}')

      expect(compile_for(:wire_format).serialize_one(PlainPost.find(1)))
        .to eq('{"id":1,"metadata":{"a":1}}')
    end

    it "emits null for invalid UTF-8, empty string, and NULL" do
      insert_raw_metadata(1, "\xFF")
      insert_raw_metadata(2, "")
      insert_raw_metadata(3, nil)

      serializer = compile_for(:wire_format)
      (1..3).each do |id|
        expect(serializer.serialize_one(PlainPost.find(id))).to eq("{\"id\":#{id},\"metadata\":null}")
      end
    end

    it "emits null for trailing garbage and NaN/Infinity" do
      skip "Requires Oj::Parser(:validate) (Oj >= 3.17.8)" unless defined?(Panko::CodeGen::JSON_VALIDATOR)

      insert_raw_metadata(1, '{"a":1}{"b":2}')
      insert_raw_metadata(2, "NaN")
      insert_raw_metadata(3, "Infinity")

      serializer = compile_for(:wire_format)
      (1..3).each do |id|
        expect(serializer.serialize_one(PlainPost.find(id))).to eq("{\"id\":#{id},\"metadata\":null}")
      end
    end
  end

  describe "in-memory unsaved Hash assignment" do
    it ":wire_format and :html_safe produce identical bytes" do
      record = PlainPost.new(id: 1, metadata: {"a" => 1})

      wire_format = compile_for(:wire_format).serialize_one(record)
      html_safe = compile_for(:html_safe).serialize_one(record)

      expect(wire_format).to eq(html_safe)
      expect(wire_format).to eq('{"id":1,"metadata":{"a":1}}')
    end
  end

  describe "String assigned to the attribute" do
    it ":wire_format leaves the caller's String unfrozen" do
      raw = +'{"a":1}'
      record = PlainPost.new(id: 1, metadata: raw)

      expect(compile_for(:wire_format).serialize_one(record)).to eq('{"id":1,"metadata":{"a":1}}')
      expect(raw).not_to be_frozen
    end
  end

  describe "in-place mutation (inherited-from-Panko stale-bytes behavior)" do
    # :wire_format reads +read_attribute_before_type_cast+, so it does not see an
    # unsaved in-place change; :html_safe reads +_read_attribute+ and does.
    it ":wire_format emits pre-mutation bytes; :html_safe emits post-mutation bytes" do
      PlainPost.create!(id: 1, metadata: {"a" => 1})
      record = PlainPost.find(1)
      record.metadata["new"] = "v"

      wire_format = compile_for(:wire_format).serialize_one(record)
      html_safe = compile_for(:html_safe).serialize_one(record)

      expect(wire_format).to eq('{"id":1,"metadata":{"a":1}}')
      expect(html_safe).to eq('{"id":1,"metadata":{"a":1,"new":"v"}}')
    end
  end

  describe "byte-divergence vs today's :html_safe" do
    # Raw SQL, so the stored JSON bytes reach the column unchanged.

    def insert_metadata_bytes(id, raw_json)
      ::ActiveRecord::Base.connection.execute(
        "INSERT INTO posts (id, metadata) VALUES (#{id}, #{::ActiveRecord::Base.connection.quote(raw_json)})"
      )
    end

    it "</script> - :wire_format keeps raw bytes; :html_safe HTML-escapes" do
      insert_metadata_bytes(1, '{"html":"</script>"}')
      record = PlainPost.find(1)

      expect(compile_for(:wire_format).serialize_one(record))
        .to eq('{"id":1,"metadata":{"html":"</script>"}}')
      expect(compile_for(:html_safe).serialize_one(record))
        .to eq('{"id":1,"metadata":{"html":"\u003c/script\u003e"}}')
    end

    it "U+2028 line separator - :wire_format keeps raw codepoint; :html_safe escapes" do
      insert_metadata_bytes(1, "{\"sep\":\"a\u2028b\"}")
      record = PlainPost.find(1)

      expect(compile_for(:wire_format).serialize_one(record))
        .to eq("{\"id\":1,\"metadata\":{\"sep\":\"a\u2028b\"}}")
      expect(compile_for(:html_safe).serialize_one(record))
        .to eq('{"id":1,"metadata":{"sep":"a\u2028b"}}')
    end

    it "U+2029 paragraph separator - :wire_format keeps raw codepoint; :html_safe escapes" do
      insert_metadata_bytes(1, "{\"sep\":\"a\u2029b\"}")
      record = PlainPost.find(1)

      expect(compile_for(:wire_format).serialize_one(record))
        .to eq("{\"id\":1,\"metadata\":{\"sep\":\"a\u2029b\"}}")
      expect(compile_for(:html_safe).serialize_one(record))
        .to eq('{"id":1,"metadata":{"sep":"a\u2029b"}}')
    end

    it "-0.0 - both modes preserve the sign" do
      insert_metadata_bytes(1, '{"v":-0.0}')
      record = PlainPost.find(1)

      expect(compile_for(:wire_format).serialize_one(record))
        .to eq('{"id":1,"metadata":{"v":-0.0}}')
      expect(compile_for(:html_safe).serialize_one(record))
        .to eq('{"id":1,"metadata":{"v":-0.0}}')
    end

    it "scientific notation - :wire_format preserves compact form; :html_safe expands" do
      insert_metadata_bytes(1, '{"v":1e-300}')
      insert_metadata_bytes(2, '{"v":1e300}')
      records = PlainPost.order(:id).to_a

      wire_format = compile_for(:wire_format).serialize_many(records)
      expect(wire_format).to eq(
        '[{"id":1,"metadata":{"v":1e-300}},{"id":2,"metadata":{"v":1e300}}]'
      )

      html_safe = compile_for(:html_safe).serialize_many(records)
      expect(html_safe).to eq(
        '[{"id":1,"metadata":{"v":1.0e-300}},{"id":2,"metadata":{"v":1.0e+300}}]'
      )
    end
  end

  describe "allocation invariant" do
    it ":wire_format total allocations ≤ :html_safe total allocations on saved records" do
      50.times do |i|
        PlainPost.create!(id: i + 1, metadata: {"category" => "tech", "tags" => %w[ruby json], "n" => i})
      end
      saved = PlainPost.order(:id).to_a

      wire_class = compile_for(:wire_format)
      html_class = compile_for(:html_safe)

      # Warm up first, so one-time first-call allocations do not count on either side.
      wire_class.serialize_many(saved)
      html_class.serialize_many(saved)

      wire_report = MemoryProfiler.report { wire_class.serialize_many(saved) }
      html_report = MemoryProfiler.report { html_class.serialize_many(saved) }

      expect(wire_report.total_allocated).to be <= html_report.total_allocated
    end

    it "allocates zero objects during validation on warm saved records" do
      skip "Requires Oj::Parser(:validate) (Oj >= 3.17.8)" unless defined?(Panko::CodeGen::JSON_VALIDATOR)

      50.times do |i|
        PlainPost.create!(id: i + 1, metadata: {"category" => "tech", "tags" => %w[ruby json], "n" => i})
      end
      raws = PlainPost.order(:id).map { |r| r.read_attribute_before_type_cast("metadata") }

      raws.each { |raw| Panko::CodeGen.valid_json?(raw) }

      report = MemoryProfiler.report do
        raws.each { |raw| Panko::CodeGen.valid_json?(raw) }
      end

      expect(report.total_allocated).to eq(0)
    end
  end
end
