# frozen_string_literal: true

module Panko::CodeGen
  module Generators
    # Indexes map each Field to its bit in the runtime filter bitmask, so
    # filtering a Field costs one bitwise test on a local Integer instead of a Hash lookup.
    module FieldIndex
      module_function

      # Look indexes up by +GeneratedNames.filter_key+, never by position:
      # {FieldWalk} emits Associations before Method Attributes.
      # Fields sharing a filter key (two Associations on one +source+) share one index,
      # so the indexes stay dense: the mask words and +FULL_MASKS+ are sized by +size+.
      def build(descriptor)
        index = {}
        fields = descriptor.attributes + descriptor.method_attributes + descriptor.associations
        fields.each do |field|
          key = GeneratedNames.filter_key(field)
          index[key] = index.size unless index.key?(key)
        end
        index
      end

      # Ruby 3.4+ +Hash#inspect+ quotes a Symbol key that is not an identifier (+"2fa": 0+).
      def to_hash_literal(field_index)
        field_index.inspect
      end
    end
  end
end
