# frozen_string_literal: true

module Panko::CodeGen
  module Generators
    # Both Record-access strategies and both output modes share this walk,
    # so field order and filter indexes cannot differ between them.
    module FieldWalk
      module_function

      # +attribute_emit+ lets the Specialized strategy pick each Attribute's
      # read from the Model's column metadata instead of one +read_expr+ for all.
      def emit_fields(descriptor, config, field_index, builder, sink, read_expr:, attribute_emit: nil, ar_model: nil)
        emit_mask_locals(field_index.size, builder)
        sink.open_record_with_attributes(descriptor, config, field_index, builder, read_expr: read_expr, ar_model: ar_model) do
          descriptor.attributes.each do |attribute|
            index = field_index.fetch(GeneratedNames.filter_key(attribute))
            if attribute_emit
              attribute_emit.call(attribute, index)
            else
              sink.attribute(attribute, read_expr.call(attribute.source), config, index, builder)
            end
          end
        end
        descriptor.associations.each_with_index do |association, position|
          sink.association(
            association, position, read_expr.call(association.source), config,
            field_index.fetch(GeneratedNames.filter_key(association)), builder
          )
        end
        descriptor.method_attributes.each_with_index do |method_attribute, position|
          sink.method_attribute(
            method_attribute, position, config,
            field_index.fetch(GeneratedNames.filter_key(method_attribute)), builder
          )
        end
        sink.close_record(builder)
      end

      def emit_mask_locals(field_count, builder)
        bits_per_word = Filter::Indexed::BITS_PER_WORD
        if field_count.between?(1, bits_per_word)
          builder.line "#{GeneratedNames.mask_local(0)} = filters.drops_mask"
        elsif field_count > bits_per_word
          word_count = (field_count + bits_per_word - 1) / bits_per_word
          masks_local = GeneratedNames.drops_masks_local
          builder.line "#{masks_local} = filters.drops_masks"
          word_count.times do |w|
            builder.line "#{GeneratedNames.mask_local(w)} = #{masks_local}[#{w}] || 0"
          end
        end
      end
      private_class_method :emit_mask_locals
    end
  end
end
