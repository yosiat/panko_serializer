# frozen_string_literal: true

module Panko::CodeGen
  module Generators
    class JsonSink < Sink
      def output
        :json
      end

      def suffix
        "JSON"
      end

      def entry_name
        GeneratedNames.write_one
      end

      def generic_entry_name
        GeneratedNames.generic_write_one
      end

      def split_hash_helper
        GeneratedNames.write_one_hash
      end

      def split_object_helper
        GeneratedNames.write_one_object
      end

      def entry_params
        "record, writer, context, scope, filters"
      end

      def emit_class_constants(descriptor, config, builder)
        subclass = defined?(ActiveSupport::IsolatedExecutionState) ? "IsolatedExecutionState" : "ThreadLocal"
        builder.line "POOL = Panko::CodeGen::WritersPool::#{subclass}.new"
      end

      def emit_datetime_scratch_buffer(descriptor, ar_model, builder)
        return unless descriptor.attributes.any? { |a| RecordAccess::Specialized.datetime_column_attribute?(a, ar_model) }
        builder.line "dt_buf = Panko::CodeGen::DateTimeFormat.scratch_buffer"
      end

      def emit_serialize_one(config, builder)
        signature = config.supports_root_key ?
          "def serialize_one(record, context: nil, scope: nil, filters: nil, root_key: nil)" :
          "def serialize_one(record, context: nil, scope: nil, filters: nil)"
        builder.line signature
        builder.indent do
          builder.line "filters = Panko::CodeGen::Filter.wrap(filters, #{GeneratedNames.field_index_const})"
          if config.supports_root_key
            builder.line "validate_root_key!(root_key)"
          end
          with_writer(builder) { emit_serialize_one_body(config, builder) }
        end
        builder.line "end"
      end

      def emit_serialize_many(config, builder)
        signature = config.supports_root_key ?
          "def serialize_many(records, context: nil, scope: nil, filters: nil, root_key: nil)" :
          "def serialize_many(records, context: nil, scope: nil, filters: nil)"
        builder.line signature
        builder.indent do
          builder.line "filters = Panko::CodeGen::Filter.wrap(filters, #{GeneratedNames.field_index_const})"
          if config.supports_root_key
            builder.line "validate_root_key!(root_key)"
          end
          with_writer(builder) { emit_serialize_many_body(config, builder) }
        end
        builder.line "end"
      end

      # Write into a writer the caller owns, so a JSON document that holds this output
      # (Panko::Response) gets it without a String copy. No pooled writer, no root key.
      def emit_serialize_to(config, builder)
        builder.line "def serialize_one_to(writer, record, key = nil, context: nil, scope: nil, filters: nil)"
        builder.indent do
          builder.line "filters = Panko::CodeGen::Filter.wrap(filters, #{GeneratedNames.field_index_const})"
          builder.line "writer.push_key(key) if key"
          builder.line "#{GeneratedNames.write_one}(record, writer, context, scope, filters)"
          builder.line "nil"
        end
        builder.line "end"
        builder.blank
        builder.line "def serialize_many_to(writer, records, key = nil, context: nil, scope: nil, filters: nil)"
        builder.indent do
          builder.line "filters = Panko::CodeGen::Filter.wrap(filters, #{GeneratedNames.field_index_const})"
          builder.line "writer.push_array(key)"
          builder.line "records.each { |r| #{GeneratedNames.write_one}(r, writer, context, scope, filters) }"
          builder.line "writer.pop"
          builder.line "nil"
        end
        builder.line "end"
      end

      def open_record(builder)
        builder.line "writer.push_object"
      end

      def close_record(builder)
        builder.line "writer.pop"
      end

      # +cast:+ exists to match {HashSink#attribute} and is ignored: Oj's +:rails+ mode formats
      # JSON values.
      def attribute(attribute, read_expr, config, index, builder, cast: true)
        builder.line filter_check_expr(index)
        builder.indent do
          push_attribute(read_expr, GeneratedNames.string_literal(attribute.name), config, builder)
        end
        builder.line "end"
      end

      def specialized_attribute(attribute, ar_model, config, index, builder)
        if RecordAccess::Specialized.json_column_attribute?(attribute, ar_model)
          json_column_attribute(attribute, config, index, builder)
        elsif RecordAccess::Specialized.datetime_column_attribute?(attribute, ar_model)
          datetime_column_attribute(attribute, config, index, builder)
        elsif RecordAccess::Specialized.date_column_attribute?(attribute, ar_model)
          date_column_attribute(attribute, config, index, builder)
        else
          attribute(attribute, RecordAccess::Specialized.attribute_read_expr(attribute, ar_model), config, index, builder)
        end
      end

      # +equal?+, not +==+, so an object that overrides +==+ cannot match +SKIP+.
      def method_attribute(method_attribute, position, config, index, builder)
        builder.line filter_check_expr(index)
        builder.indent do
          builder.line "value = #{method_attribute_call_expression(method_attribute, position)}"
          builder.line "unless value.equal?(Panko::CodeGen::SKIP)"
          builder.indent do
            builder.line "writer.push_value(value, #{GeneratedNames.string_literal(method_attribute.name)})"
          end
          builder.line "end"
        end
        builder.line "end"
      end

      def association(association, position, source_read_expr, config, index, builder)
        key_lit = GeneratedNames.string_literal(association.name)
        builder.line filter_check_expr(index)
        builder.indent do
          with_if_guard(association, position, builder) do
            case association.kind
            when :has_one
              builder.line "value = #{source_read_expr}"
              if config.null_for_missing_has_one
                has_one_default(association, position, key_lit, builder)
              else
                has_one_omit(association, position, key_lit, builder)
              end
            when :has_many
              has_many(association, position, source_read_expr, key_lit, builder)
            end
          end
        end
        builder.line "end"
      end

      private

      # +result+ starts nil so a body that raises hands checkin nil, and the writer is dropped.
      def with_writer(builder, &)
        builder.line "writer = POOL.checkout"
        builder.line "result = nil"
        builder.line "begin"
        builder.indent(&)
        builder.line "ensure"
        builder.indent do
          builder.line "POOL.checkin(writer, result)"
        end
        builder.line "end"
      end

      def emit_serialize_one_body(config, builder)
        if config.supports_root_key
          builder.line "if root_key"
          builder.indent do
            builder.line "writer.push_object"
            builder.line "writer.push_key(root_key)"
          end
          builder.line "end"
        end
        builder.line "#{GeneratedNames.write_one}(record, writer, context, scope, filters)"
        builder.line "writer.pop if root_key" if config.supports_root_key
        builder.line "result = writer.to_s"
        builder.line "result.chomp!"
        builder.line "result"
      end

      def emit_serialize_many_body(config, builder)
        if config.supports_root_key
          builder.line "writer.push_object if root_key"
          builder.line "writer.push_array(root_key)"
        else
          builder.line "writer.push_array"
        end
        builder.line "records.each { |r| #{GeneratedNames.write_one}(r, writer, context, scope, filters) }"
        builder.line "writer.pop"
        builder.line "writer.pop if root_key" if config.supports_root_key
        builder.line "result = writer.to_s"
        builder.line "result.chomp!"
        builder.line "result"
      end

      # A non-nil +has_one+ pushes its key separately instead of +push_object("name")+: the
      # child's +_write_one+ opens its own +push_object+ frame.
      def has_one_default(association, position, key_lit, builder)
        builder.line "if value.nil?"
        builder.indent { builder.line "writer.push_value(nil, #{key_lit})" }
        builder.line "else"
        builder.indent do
          builder.line "writer.push_key(#{key_lit})"
          child_write(association, position, "value", builder) do |ivar|
            "#{ivar}.#{GeneratedNames.write_one}(value, writer, context, scope, #{child_filter_expr(association)})"
          end
        end
        builder.line "end"
      end

      def has_one_omit(association, position, key_lit, builder)
        builder.line "unless value.nil?"
        builder.indent do
          builder.line "writer.push_key(#{key_lit})"
          child_write(association, position, "value", builder) do |ivar|
            "#{ivar}.#{GeneratedNames.write_one}(value, writer, context, scope, #{child_filter_expr(association)})"
          end
        end
        builder.line "end"
      end

      def has_many(association, position, source_read_expr, key_lit, builder)
        builder.line "child_filter = #{child_filter_expr(association)}"
        builder.line "writer.push_array(#{key_lit})"
        builder.line "#{source_read_expr}.each do |element|"
        builder.indent do
          child_write(association, position, "element", builder) do |ivar|
            "#{ivar}.#{GeneratedNames.write_one}(element, writer, context, scope, child_filter)"
          end
        end
        builder.line "end"
        builder.line "writer.pop"
      end

      # Raw column bytes are pushed only after strict validation accepts them; anything else
      # (non-String, empty/whitespace, malformed) falls back to the typed read.
      def json_column_attribute(attribute, config, index, builder)
        if config.json_column_emit == :html_safe
          attribute(attribute, "record._read_attribute(#{GeneratedNames.string_literal(attribute.source)})", config, index, builder)
          return
        end
        source_lit = GeneratedNames.string_literal(attribute.source)
        key_lit = GeneratedNames.string_literal(attribute.name)
        builder.line filter_check_expr(index)
        builder.indent do
          builder.line %(raw = record.read_attribute_before_type_cast(#{source_lit}))
          # A frozen raw (database bytes after the first validation) skips the ownership check.
          builder.line "if Panko::CodeGen.valid_json?(raw, !raw.frozen? && record.__send__(:attribute_came_from_user?, #{source_lit}))"
          builder.indent do
            if config.omit_nil_attributes
              builder.line "writer.push_json(raw, #{key_lit}) unless Panko::CodeGen::JSON_NULL_TEXT.match?(raw)"
            else
              builder.line "writer.push_json(raw, #{key_lit})"
            end
          end
          builder.line "else"
          builder.indent do
            push_attribute("record._read_attribute(#{source_lit})", key_lit, config, builder)
          end
          builder.line "end"
        end
        builder.line "end"
      end

      def datetime_column_attribute(attribute, config, index, builder)
        raw_column_attribute(attribute, config, index, builder) do |source_lit|
          "Panko::CodeGen::DateTimeFormat.format_raw_into(record.read_attribute_before_type_cast(#{source_lit}), dt_buf)"
        end
      end

      def date_column_attribute(attribute, config, index, builder)
        raw_column_attribute(attribute, config, index, builder) do |source_lit|
          "Panko::CodeGen::DateFormat.format_raw(record.read_attribute_before_type_cast(#{source_lit}))"
        end
      end

      def raw_column_attribute(attribute, config, index, builder)
        source_lit = GeneratedNames.string_literal(attribute.source)
        builder.line filter_check_expr(index)
        builder.indent do
          builder.line "value = #{yield source_lit}"
          push_attribute("value || record._read_attribute(#{source_lit})", GeneratedNames.string_literal(attribute.name), config, builder)
        end
        builder.line "end"
      end

      # With +omit_nil_attributes+ a nil value writes no key, where it would otherwise write +null+.
      def push_attribute(value_expr, key_lit, config, builder)
        unless config.omit_nil_attributes
          builder.line "writer.push_value(#{value_expr}, #{key_lit})"
          return
        end
        builder.line "value = #{value_expr}"
        builder.line "writer.push_value(value, #{key_lit}) unless value.nil?"
      end
    end
  end
end
