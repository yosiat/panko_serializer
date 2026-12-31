# frozen_string_literal: true

require "active_support/core_ext/object/blank"
require "active_support/core_ext/string/inflections"
require "active_support/core_ext/module/introspection"

class Panko::SerializerResolver
  class << self
    def resolve(name, from)
      serializer_const = nil

      namespace = namespace_for(from)

      if namespace.present?
        serializer_const = safe_serializer_get("#{namespace}::#{name.singularize.camelize}Serializer")
      end

      serializer_const ||= safe_serializer_get("#{name.singularize.camelize}Serializer")
      serializer_const ||= safe_serializer_get(name)
      serializer_const
    end

    # For a name given as a String option. The namespace comes last, so names that
    # +resolve+ already finds keep their serializer.
    def resolve_given_name(name, from)
      resolve(name, from) || safe_serializer_get("#{namespace_for(from)}::#{name}")
    end

    private

    def namespace_for(from)
      from.module_parent_name
    end

    def safe_serializer_get(name)
      const = Object.const_get(name)
      (const.is_a?(Class) && const < Panko::Serializer) ? const : nil
    rescue NameError
      nil
    end
  end
end
