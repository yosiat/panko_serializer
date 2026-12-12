# frozen_string_literal: true

module Panko::CodeGen
  module Filter
    # Takes the same interface as +Indexed::Mask+ so generated code calls
    # one shape whether or not filters were given.
    module None
      ZERO_MASKS = Array.new(16, 0).freeze

      def self.drops?(_index)
        false
      end

      def self.drops_mask
        0
      end

      def self.drops_masks
        ZERO_MASKS
      end

      def self.child(_source, _field_index)
        self
      end

      freeze
    end
  end
end
