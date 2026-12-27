# frozen_string_literal: true

module Panko::CodeGen
  module Generators
    module RecordAccess
      # Both field bodies are inlined under one +is_a?(Hash)+ branch: this saves a call per record,
      # and each arm owns its call sites, so a Hash and an object never share one inline cache.
      module Generic
        # Above this field count the two bodies go into separate helper methods, which halves each
        # method's size for JITs that compile whole methods (ZJIT).
        FUSED_DISPATCH_MAX_FIELDS = 64

        def self.emit(descriptor, config, field_index, builder, sink, method_name: sink.entry_name)
          if split_dispatch?(descriptor)
            emit_split(descriptor, config, field_index, builder, sink, method_name: method_name)
          else
            emit_fused(descriptor, config, field_index, builder, sink, method_name: method_name)
          end
          # Guarded specialized classes emit a generic twin via method_name == _generic_to_hash;
          # that fallback handles Filter::None directly instead of duplicating an unfiltered twin.
          return unless sink.output == :hash && method_name == sink.entry_name
          builder.blank
          emit_unfiltered(descriptor, config, builder, sink)
        end

        def self.emit_fused(descriptor, config, field_index, builder, sink, method_name:)
          builder.line "def #{method_name}(#{sink.entry_params})"
          builder.indent do
            emit_parent_class_ivar_writes(descriptor, builder)
            emit_dispatch_branches(config, builder) do |read_expr|
              FieldWalk.emit_fields(descriptor, config, field_index, builder, sink, read_expr: read_expr)
            end
          end
          builder.line "end"
        end

        def self.emit_split(descriptor, config, field_index, builder, sink, method_name:)
          emit_split_body(
            descriptor, config, builder,
            method_name: method_name,
            params: sink.entry_params,
            hash_helper: sink.split_hash_helper,
            object_helper: sink.split_object_helper
          ) do |read_expr|
            FieldWalk.emit_fields(descriptor, config, field_index, builder, sink, read_expr: read_expr)
          end
        end

        def self.emit_unfiltered(descriptor, config, builder, sink)
          params = "record, #{sink.call_args}"
          if split_dispatch?(descriptor)
            emit_split_body(
              descriptor, config, builder,
              method_name: GeneratedNames.to_hash_unfiltered,
              params: params,
              hash_helper: GeneratedNames.to_hash_unfiltered_hash,
              object_helper: GeneratedNames.to_hash_unfiltered_object
            ) do |read_expr|
              sink.emit_unfiltered_fields(descriptor, config, builder, read_expr: read_expr)
            end
          else
            builder.line "def #{GeneratedNames.to_hash_unfiltered}(#{params})"
            builder.indent do
              emit_parent_class_ivar_writes(descriptor, builder)
              emit_dispatch_branches(config, builder) do |read_expr|
                sink.emit_unfiltered_fields(descriptor, config, builder, read_expr: read_expr)
              end
            end
            builder.line "end"
          end
        end

        def self.emit_split_body(descriptor, config, builder, method_name:, params:, hash_helper:, object_helper:, &emit_body)
          builder.line "def #{method_name}(#{params})"
          builder.indent do
            emit_parent_class_ivar_writes(descriptor, builder)
            builder.line "if record.is_a?(Hash)"
            builder.indent { builder.line "#{hash_helper}(#{params})" }
            builder.line "else"
            builder.indent { builder.line "#{object_helper}(#{params})" }
            builder.line "end"
          end
          builder.line "end"
          builder.blank
          builder.line "def #{hash_helper}(#{params})"
          builder.indent { emit_body.call(->(source) { hash_read_expr(source, config) }) }
          builder.line "end"
          builder.blank
          builder.line "def #{object_helper}(#{params})"
          builder.indent { emit_body.call(->(source) { GeneratedNames.method_call("record", source) }) }
          builder.line "end"
        end

        def self.emit_dispatch_branches(config, builder)
          builder.line "if record.is_a?(Hash)"
          builder.indent { yield ->(source) { hash_read_expr(source, config) } }
          builder.line "else"
          builder.indent { yield ->(source) { GeneratedNames.method_call("record", source) } }
          builder.line "end"
        end

        def self.split_dispatch?(descriptor)
          descriptor.attributes.size + descriptor.method_attributes.size + descriptor.associations.size >
            FUSED_DISPATCH_MAX_FIELDS
        end

        # Only a Symbol-body Method Attribute reads +@object+ / +@context+ / +@scope+ on +self+;
        # Callable bodies get them as arguments, so without one the writes are wasted work per record.
        def self.emit_parent_class_ivar_writes(descriptor, builder)
          return if descriptor.method_attributes.none? { |method_attribute| method_attribute.body.is_a?(Symbol) }
          builder.line "@object = record"
          builder.line "@context = context"
          builder.line "@scope = scope"
        end

        def self.hash_read_expr(source_name, config)
          case config.hash_record_key_type
          when :symbol then "record[#{GeneratedNames.symbol_literal(source_name)}]"
          else "record[#{GeneratedNames.string_literal(source_name)}]"
          end
        end
      end
    end
  end
end
