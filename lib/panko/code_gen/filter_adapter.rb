# frozen_string_literal: true

require_relative "../code_gen"

module Panko
  module CodeGen
    # Translates Panko's +only:+/+except:+ filters into the engine's runtime Filter shape.
    module FilterAdapter
      module_function

      def to_engine_filters(only, except)
        if except.nil?
          return {} if only.nil?
          return only.empty? ? {} : {only: only} if only.is_a?(::Array)
          return hash_to_engine(only, :only) if only.is_a?(::Hash)
          raise ArgumentError, "filters must be an Array or Hash, got #{only.class}"
        end

        if only.nil?
          return except.empty? ? {} : {except: except} if except.is_a?(::Array)
          return hash_to_engine(except, :except) if except.is_a?(::Hash)
          raise ArgumentError, "filters must be an Array or Hash, got #{except.class}"
        end

        if only.is_a?(::Array) && except.is_a?(::Array)
          if only.empty?
            return except.empty? ? {} : {except: except}
          end
          return {only: except.empty? ? only : only - except}
        end

        merge_both(only, except)
      end

      def hash_to_engine(hash, key_name)
        result = {}
        only_mode = key_name == :only
        hash.each do |key, value|
          if key == :instance
            attrs = Array(value)
            result[key_name] = attrs unless attrs.empty?
          else
            result[key] = only_mode ? to_engine_filters(value, nil) : to_engine_filters(nil, value)
          end
        end
        result
      end
      private_class_method :hash_to_engine

      def merge_both(only, except)
        only_attrs = extract_attrs(only)
        except_attrs = extract_attrs(except)

        result = {}
        # Filter.wrap raises when one level has both :only and :except, so both fold into :only.
        if !only_attrs.empty?
          result[:only] = except_attrs.empty? ? only_attrs : only_attrs - except_attrs
        elsif !except_attrs.empty?
          result[:except] = except_attrs
        end

        only_is_hash = only.is_a?(::Hash)
        except_is_hash = except.is_a?(::Hash)

        if only_is_hash
          only.each do |source, sub_only|
            next if source == :instance
            sub_except = except_is_hash ? except[source] : nil
            result[source] = to_engine_filters(sub_only, sub_except)
          end
        end

        if except_is_hash
          except.each do |source, sub_except|
            next if source == :instance
            next if only_is_hash && only.key?(source)
            result[source] = to_engine_filters(nil, sub_except)
          end
        end

        result
      end
      private_class_method :merge_both

      def extract_attrs(filter)
        case filter
        when ::Array then filter
        when ::Hash
          inst = filter[:instance]
          Array(inst)
        else
          raise ArgumentError, "filters must be an Array or Hash, got #{filter.class}"
        end
      end
      private_class_method :extract_attrs
    end
  end
end
