# frozen_string_literal: true

require_relative "../code_gen"
require_relative "serializer_cache"
require_relative "filter_adapter"

module Panko
  module CodeGen
    module Runtime
      module_function

      def runtime_filters(serializer_class, context, scope, only, except)
        if serializer_class.respond_to?(:filters_for)
          overrides = serializer_class.filters_for(context, scope)
          if overrides
            only = overrides.fetch(:only, only)
            except = overrides.fetch(:except, except)
          end
        end
        only = nil if blank?(only)
        except = nil if blank?(except)
        return nil if only.nil? && except.nil?
        FilterAdapter.to_engine_filters(only, except)
      end

      def blank?(filter)
        return true if filter.nil?
        return filter.empty? if filter.is_a?(::Array) || filter.is_a?(::Hash)
        filter.respond_to?(:empty?) && filter.empty?
      end
    end
  end
end
