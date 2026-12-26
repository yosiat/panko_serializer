# frozen_string_literal: true

module Panko::CodeGen
  module Generators
    # Values go through +Panko::CodeGen.cast_datetime+ so Hash mode matches what
    # Oj's +:rails+ mode does to them in JSON mode.
    class HashSink < Sink
      # Attribute counts for which a filtered record can start from a literal. Measured on Ruby 4.1:
      # with 3 attributes adding the keys is faster, and above 8 ZJIT gains nothing.
      FILTERED_LITERAL_ATTRIBUTES = (4..8)

      def output
        :hash
      end

      def suffix
        "Hash"
      end

      def entry_name
        GeneratedNames.to_hash
      end

      def generic_entry_name
        GeneratedNames.generic_to_hash
      end

      def split_hash_helper
        GeneratedNames.to_hash_hash
      end

      def split_object_helper
        GeneratedNames.to_hash_object
      end

      def entry_params
        "record, context, scope, filters"
      end

      # Hash mode needs no constants beyond +FIELD_INDEX+.
      def emit_class_constants(descriptor, config, builder)
      end

      def emit_serialize_one(config, builder)
        signature = config.supports_root_key ?
          "def serialize_one(record, context: nil, scope: nil, filters: nil, root_key: nil)" :
          "def serialize_one(record, context: nil, scope: nil, filters: nil)"
        builder.line signature
        builder.indent do
          if config.supports_root_key
            builder.line "validate_root_key!(root_key)"
            emit_serialize_branch(builder, "#{GeneratedNames.to_hash_unfiltered}(record, context, scope)",
              "#{GeneratedNames.to_hash}(record, context, scope, filters)", assign_result: true)
            builder.line "root_key ? {root_key => result} : result"
          else
            emit_serialize_branch(builder, "#{GeneratedNames.to_hash_unfiltered}(record, context, scope)",
              "#{GeneratedNames.to_hash}(record, context, scope, filters)", assign_result: false)
          end
        end
        builder.line "end"
      end

      def emit_serialize_many(config, builder)
        signature = config.supports_root_key ?
          "def serialize_many(records, context: nil, scope: nil, filters: nil, root_key: nil)" :
          "def serialize_many(records, context: nil, scope: nil, filters: nil)"
        builder.line signature
        builder.indent do
          if config.supports_root_key
            builder.line "validate_root_key!(root_key)"
            emit_serialize_branch(builder,
              "records.map { |r| #{GeneratedNames.to_hash_unfiltered}(r, context, scope) }",
              "records.map { |r| #{GeneratedNames.to_hash}(r, context, scope, filters) }",
              assign_result: true)
            builder.line "root_key ? {root_key => result} : result"
          else
            emit_serialize_branch(builder,
              "records.map { |r| #{GeneratedNames.to_hash_unfiltered}(r, context, scope) }",
              "records.map { |r| #{GeneratedNames.to_hash}(r, context, scope, filters) }",
              assign_result: false)
          end
        end
        builder.line "end"
      end

      def open_record(builder)
        builder.line "result = {}"
      end

      # On Ruby 4.1 a Hash grows by reallocating, so adding keys one by one costs more than a literal.
      # A dropped key is deleted from the literal, which pays off only while at most one is dropped:
      # +dropped & (dropped - 1)+ is 0 for no bit or one bit.
      def open_record_with_attributes(descriptor, config, field_index, builder, read_expr:, ar_model:)
        unless filtered_literal?(descriptor, config)
          open_record(builder)
          yield
          return
        end

        checks = descriptor.attributes.map { |attribute| 1 << field_index.fetch(GeneratedNames.filter_key(attribute)) }
        mask = GeneratedNames.mask_local(0)
        builder.line "dropped = #{mask} & #{checks.reduce(:|)}"
        builder.line "if (dropped & (dropped - 1)) == 0"
        builder.indent do
          entries = descriptor.attributes.zip(checks).map do |attribute, bit|
            "#{key_literal(attribute.name, config)} => " \
              "((#{mask} & #{bit}) == 0 ? #{prefix_attribute_value(attribute, config, read_expr, ar_model)} : nil)"
          end
          emit_prefix_hash(entries, true, builder)
          descriptor.attributes.zip(checks) do |attribute, bit|
            builder.line "result.delete(#{key_literal(attribute.name, config)}) if (#{mask} & #{bit}) != 0"
          end
        end
        builder.line "else"
        builder.indent do
          open_record(builder)
          yield
        end
        builder.line "end"
      end

      def close_record(builder)
        builder.line "result"
      end

      # +cast: false+ skips +cast_datetime+ when the column type proves the cast would
      # return the value unchanged; the wrapper otherwise runs on every write.
      def attribute(attribute, read_expr, config, index, builder, cast: true)
        builder.line filter_check_expr(index)
        builder.indent { attribute_body(attribute, read_expr, config, builder, cast: cast) }
        builder.line "end"
      end

      def specialized_attribute(attribute, ar_model, config, index, builder)
        if RecordAccess::Specialized.datetime_column_attribute?(attribute, ar_model)
          datetime_column_attribute(attribute, config, index, builder)
        else
          attribute(
            attribute,
            RecordAccess::Specialized.attribute_read_expr(attribute, ar_model),
            config,
            index,
            builder,
            cast: !RecordAccess::Specialized.plain_column_attribute?(attribute, ar_model)
          )
        end
      end

      def method_attribute(method_attribute, position, config, index, builder)
        builder.line filter_check_expr(index)
        builder.indent { emit_method_attribute_body(method_attribute, position, config, builder) }
        builder.line "end"
      end

      def association(association, position, source_read_expr, config, index, builder)
        builder.line filter_check_expr(index)
        builder.indent { emit_association_body(association, position, source_read_expr, config, builder, filtered: true) }
        builder.line "end"
      end

      def emit_unfiltered_fields(descriptor, config, builder, read_expr:, ar_model: nil)
        indexed_assocs = descriptor.associations.each_with_index.to_a
        # Stop at the first non-qualifying association so Ruby Hash key insertion order
        # stays identical to FieldWalk when trailing fields are added after the literal.
        # Under omit_nil_attributes a nil attribute writes no key, so no field fits a literal.
        literal = !config.omit_nil_attributes
        prefix_assocs = literal ? indexed_assocs.take_while { |assoc, _| unconditional_association?(assoc, config) } : []
        trailing_assocs = indexed_assocs.drop(prefix_assocs.size)
        # Method attributes come last, so they fit the literal only when no association trails it.
        literal_methods = literal && trailing_assocs.empty?
        has_trailing = !literal || !trailing_assocs.empty? || !descriptor.method_attributes.empty?

        prefix_entries = literal ? build_prefix_entries(descriptor, prefix_assocs, config, read_expr, ar_model) : []
        prefix_entries.concat(prefix_method_attribute_entries(descriptor, config)) if literal_methods
        emit_prefix_hash(prefix_entries, has_trailing, builder)
        return unless has_trailing

        unless literal
          descriptor.attributes.each do |attribute|
            unfiltered_attribute(attribute, config, read_expr, ar_model, builder)
          end
        end
        trailing_assocs.each do |assoc, position|
          emit_association_body(assoc, position, read_expr.call(assoc.source), config, builder, filtered: false)
        end
        descriptor.method_attributes.each_with_index do |method_attribute, position|
          if literal_methods
            emit_skip_delete(method_attribute, position, config, builder)
          else
            emit_method_attribute_body(method_attribute, position, config, builder)
          end
        end
        builder.line "result"
      end

      private

      # Under omit_nil_attributes a nil attribute writes no key, so no attribute fits a literal.
      # Attributes hold the lowest filter indexes, so this few always sit in the first mask word.
      def filtered_literal?(descriptor, config)
        !config.omit_nil_attributes && FILTERED_LITERAL_ATTRIBUTES.cover?(descriptor.attributes.size)
      end

      def emit_serialize_branch(builder, unfiltered_expr, filtered_expr, assign_result:)
        prefix = assign_result ? "result = " : ""
        builder.line "#{prefix}if filters.nil? || filters.empty?"
        builder.indent { builder.line unfiltered_expr }
        builder.line "else"
        builder.indent do
          builder.line "filters = Panko::CodeGen::Filter.wrap(filters, #{GeneratedNames.field_index_const})"
          builder.line filtered_expr
        end
        builder.line "end"
      end

      # A has_one only belongs in the literal when nil still writes its key; under
      # null_for_missing_has_one: false, a nil association must omit the key.
      def unconditional_association?(association, config)
        association.if.nil? && association.variants.empty? &&
          (association.kind == :has_many || config.null_for_missing_has_one)
      end

      def build_prefix_entries(descriptor, prefix_assocs, config, read_expr, ar_model)
        entries = descriptor.attributes.map do |attribute|
          prefix_attribute_entry(attribute, config, read_expr, ar_model)
        end
        prefix_assocs.each do |assoc, position|
          entries << prefix_association_entry(assoc, position, read_expr.call(assoc.source), config)
        end
        entries
      end

      def unfiltered_attribute(attribute, config, read_expr, ar_model, builder)
        if ar_model && RecordAccess::Specialized.datetime_column_attribute?(attribute, ar_model)
          return datetime_column_attribute_body(attribute, config, builder)
        end
        expr = ar_model ? RecordAccess::Specialized.attribute_read_expr(attribute, ar_model) : read_expr.call(attribute.source)
        cast = !ar_model || !RecordAccess::Specialized.plain_column_attribute?(attribute, ar_model)
        attribute_body(attribute, expr, config, builder, cast: cast)
      end

      def attribute_body(attribute, read_expr, config, builder, cast:)
        key_lit = key_literal(attribute.name, config)
        if config.omit_nil_attributes
          builder.line "value = #{read_expr}"
          builder.line "result[#{key_lit}] = #{cast ? "Panko::CodeGen.cast_datetime(value)" : "value"} unless value.nil?"
        else
          builder.line "result[#{key_lit}] = #{cast ? "Panko::CodeGen.cast_datetime(#{read_expr})" : read_expr}"
        end
      end

      def prefix_attribute_entry(attribute, config, read_expr, ar_model)
        "#{key_literal(attribute.name, config)} => #{prefix_attribute_value(attribute, config, read_expr, ar_model)}"
      end

      def prefix_attribute_value(attribute, config, read_expr, ar_model)
        if ar_model && RecordAccess::Specialized.datetime_column_attribute?(attribute, ar_model)
          source_lit = GeneratedNames.string_literal(attribute.source)
          return "(Panko::CodeGen::DateTimeFormat.format_raw(record.read_attribute_before_type_cast(#{source_lit})) || " \
            "Panko::CodeGen.cast_datetime(record._read_attribute(#{source_lit})))"
        end
        expr = ar_model ? RecordAccess::Specialized.attribute_read_expr(attribute, ar_model) : read_expr.call(attribute.source)
        cast = !ar_model || !RecordAccess::Specialized.plain_column_attribute?(attribute, ar_model)
        cast ? "Panko::CodeGen.cast_datetime(#{expr})" : expr
      end

      def prefix_association_entry(association, position, source_read_expr, config)
        key_lit = key_literal(association.name, config)
        ivar = GeneratedNames.serializer_ivar(position)
        case association.kind
        when :has_one
          "#{key_lit} => ((value = #{source_read_expr}).nil? ? nil : #{ivar}.#{GeneratedNames.to_hash_unfiltered}(value, context, scope))"
        when :has_many
          "#{key_lit} => #{source_read_expr}&.map { |element| #{ivar}.#{GeneratedNames.to_hash_unfiltered}(element, context, scope) }"
        end
      end

      # Each value keeps its own local so {#emit_skip_delete} can test it after the literal.
      def prefix_method_attribute_entries(descriptor, config)
        descriptor.method_attributes.each_with_index.map do |method_attribute, position|
          local = GeneratedNames.method_value_local(position)
          "#{key_literal(method_attribute.name, config)} => " \
            "((#{local} = #{method_attribute_call_expression(method_attribute, position)}).equal?(Panko::CodeGen::SKIP) ? " \
            "nil : Panko::CodeGen.cast_datetime(#{local}))"
        end
      end

      # A skipped key is written and then deleted: adding keys to a built Hash costs every
      # record, a delete costs only the records that return +SKIP+.
      def emit_skip_delete(method_attribute, position, config, builder)
        builder.line "result.delete(#{key_literal(method_attribute.name, config)}) " \
          "if #{GeneratedNames.method_value_local(position)}.equal?(Panko::CodeGen::SKIP)"
      end

      def emit_prefix_hash(entries, has_trailing, builder)
        opener = has_trailing ? "result = {" : "{"
        if entries.empty?
          builder.line "#{opener}}"
          return
        end
        builder.line opener
        builder.indent do
          last_index = entries.size - 1
          entries.each_with_index do |entry, idx|
            builder.line((idx < last_index) ? "#{entry}," : entry)
          end
        end
        builder.line "}"
      end

      def emit_method_attribute_body(method_attribute, position, config, builder)
        builder.line "value = #{method_attribute_call_expression(method_attribute, position)}"
        builder.line "unless value.equal?(Panko::CodeGen::SKIP)"
        builder.indent do
          builder.line "result[#{key_literal(method_attribute.name, config)}] = Panko::CodeGen.cast_datetime(value)"
        end
        builder.line "end"
      end

      def emit_association_body(association, position, source_read_expr, config, builder, filtered:)
        key_lit = key_literal(association.name, config)
        with_if_guard(association, position, builder) do
          case association.kind
          when :has_one
            builder.line "value = #{source_read_expr}"
            if config.null_for_missing_has_one
              has_one_default(association, position, key_lit, builder, filtered: filtered)
            else
              has_one_omit(association, position, key_lit, builder, filtered: filtered)
            end
          when :has_many
            has_many(association, position, source_read_expr, key_lit, builder, filtered: filtered)
          end
        end
      end

      def key_literal(name, config)
        case config.hash_output_key_type
        when :symbol then GeneratedNames.symbol_literal(name)
        else GeneratedNames.string_literal(name)
        end
      end

      def has_one_default(association, position, key_lit, builder, filtered:)
        builder.line "result[#{key_lit}] = if value.nil?"
        builder.indent { builder.line "nil" }
        builder.line "else"
        builder.indent do
          if filtered
            emit_filtered_child_branch(association, position, "value", builder)
          else
            child_write(association, position, "value", builder) do |ivar|
              "#{ivar}.#{GeneratedNames.to_hash_unfiltered}(value, context, scope)"
            end
          end
        end
        builder.line "end"
      end

      def has_one_omit(association, position, key_lit, builder, filtered:)
        builder.line "unless value.nil?"
        builder.indent do
          if filtered
            emit_filtered_child_branch(association, position, "value", builder, assign_to: "result[#{key_lit}] = ")
          elsif association.variants.empty?
            builder.line "result[#{key_lit}] = #{GeneratedNames.serializer_ivar(position)}." \
              "#{GeneratedNames.to_hash_unfiltered}(value, context, scope)"
          else
            builder.line "result[#{key_lit}] = begin"
            builder.indent do
              child_write(association, position, "value", builder) do |ivar|
                "#{ivar}.#{GeneratedNames.to_hash_unfiltered}(value, context, scope)"
              end
            end
            builder.line "end"
          end
        end
        builder.line "end"
      end

      def emit_filtered_child_branch(association, position, record_expr, builder, assign_to: nil)
        builder.line "child_filter = #{child_filter_expr(association)}"
        builder.line "#{assign_to}if child_filter.equal?(Panko::CodeGen::Filter::None)"
        builder.indent do
          child_write(association, position, record_expr, builder) do |ivar|
            "#{ivar}.#{GeneratedNames.to_hash_unfiltered}(#{record_expr}, context, scope)"
          end
        end
        builder.line "else"
        builder.indent do
          child_write(association, position, record_expr, builder) do |ivar|
            "#{ivar}.#{GeneratedNames.to_hash}(#{record_expr}, context, scope, child_filter)"
          end
        end
        builder.line "end"
      end

      # +child_filter+ is looked up once per record, not once per element.
      def has_many(association, position, source_read_expr, key_lit, builder, filtered:)
        unless filtered
          has_many_assign(association, position, source_read_expr, key_lit, builder) do |ivar|
            "#{ivar}.#{GeneratedNames.to_hash_unfiltered}(element, context, scope)"
          end
          return
        end

        builder.line "child_filter = #{child_filter_expr(association)}"
        builder.line "if child_filter.equal?(Panko::CodeGen::Filter::None)"
        builder.indent do
          has_many_assign(association, position, source_read_expr, key_lit, builder) do |ivar|
            "#{ivar}.#{GeneratedNames.to_hash_unfiltered}(element, context, scope)"
          end
        end
        builder.line "else"
        builder.indent do
          has_many_assign(association, position, source_read_expr, key_lit, builder) do |ivar|
            "#{ivar}.#{GeneratedNames.to_hash}(element, context, scope, child_filter)"
          end
        end
        builder.line "end"
      end

      def has_many_assign(association, position, source_read_expr, key_lit, builder, &call_for)
        if association.variants.empty?
          builder.line "result[#{key_lit}] = #{source_read_expr}&.map { |element| #{call_for.call(GeneratedNames.serializer_ivar(position))} }"
          return
        end
        builder.line "result[#{key_lit}] = #{source_read_expr}&.map do |element|"
        builder.indent do
          child_write(association, position, "element", builder, &call_for)
        end
        builder.line "end"
      end

      # +format_raw+ returns nil for raw values it cannot format; the typed-read
      # fallback then goes through +cast_datetime+ so a Time still becomes a String.
      def datetime_column_attribute(attribute, config, index, builder)
        builder.line filter_check_expr(index)
        builder.indent { datetime_column_attribute_body(attribute, config, builder) }
        builder.line "end"
      end

      def datetime_column_attribute_body(attribute, config, builder)
        source_lit = GeneratedNames.string_literal(attribute.source)
        builder.line "value = Panko::CodeGen::DateTimeFormat.format_raw(record.read_attribute_before_type_cast(#{source_lit}))"
        if config.omit_nil_attributes
          builder.line "value = Panko::CodeGen.cast_datetime(record._read_attribute(#{source_lit})) if value.nil?"
          builder.line "result[#{key_literal(attribute.name, config)}] = value unless value.nil?"
        else
          builder.line "result[#{key_literal(attribute.name, config)}] = value || " \
            "Panko::CodeGen.cast_datetime(record._read_attribute(#{source_lit}))"
        end
      end
    end
  end
end
