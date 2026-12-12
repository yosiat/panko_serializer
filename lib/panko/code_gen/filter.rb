# frozen_string_literal: true

require_relative "filters/none"
require_relative "filters/indexed"

module Panko::CodeGen
  module Filter
    MISSING_FIELD_INDEX_MSG =
      "Filter.wrap: a non-empty filters Hash requires a field_index (the Generated Class's FIELD_INDEX)"

    # Validates every level here, once per call, so the generated per-record
    # bodies need no validation branches.
    def self.wrap(filters, field_index = nil)
      return None if filters.nil? || filters.empty?

      if filters.size == 1
        if (only = filters[:only]).is_a?(::Array)
          raise ArgumentError, MISSING_FIELD_INDEX_MSG if field_index.nil?
          return Indexed.build_only(only, field_index)
        elsif (except = filters[:except]).is_a?(::Array)
          raise ArgumentError, MISSING_FIELD_INDEX_MSG if field_index.nil?
          return Indexed.build_except(except, field_index)
        end
      end

      validate_no_only_except_co_supply!(filters)
      raise ArgumentError, MISSING_FIELD_INDEX_MSG if field_index.nil?
      Indexed.build(filters, field_index)
    end

    def self.validate_no_only_except_co_supply!(hash)
      if hash.key?(:only) && hash.key?(:except)
        raise ArgumentError,
          "filters: cannot supply both :only and :except at the same level " \
          "(got only: #{hash[:only].inspect}, except: #{hash[:except].inspect})"
      end
      hash.each_value do |value|
        validate_no_only_except_co_supply!(value) if value.is_a?(Hash)
      end
    end
    private_class_method :validate_no_only_except_co_supply!
  end
end
