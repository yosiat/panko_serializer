# frozen_string_literal: true

module Panko::CodeGen
  # Fiber-local stack of Generated Class instances. Only instances that serializing leaves
  # unchanged are kept; a tree whose serializers have method attributes gets a new one per call.
  #
  # After a code reload or SerializerCache.reset!, each fiber keeps its old stack (and the old
  # class) until it ends. Accepted: reloads are a development feature and reset! is for tests.
  class InstancePool
    def initialize(key, compiled, descriptor)
      # The pool's own object_id keeps a pool rebuilt after SerializerCache.reset! off the old
      # pool's stacks, which hold instances of the old compiled class.
      @key = :"#{key}_#{object_id}"
      @compiled = compiled
      @descriptor = descriptor
      @reusable = !runs_serializer_methods?(descriptor)
    end

    # Returns the stack itself so a checkout and checkin cost one +Thread.current+ lookup.
    # When instances are not reusable it is a throwaway Array: checkout builds, checkin drops.
    def stack
      return [] unless @reusable
      Thread.current[@key] ||= []
    end

    def build
      @compiled.new(descriptor: @descriptor)
    end

    private

    # A method attribute runs the serializer's own methods on the instance, and they can leave
    # anything behind: a memo, the record, the context. Nested serializers live in the root
    # instance, so one method attribute anywhere in the tree counts.
    def runs_serializer_methods?(descriptor)
      Generators::DescriptorWalk.in_emit_order(descriptor).any? do |node|
        node.method_attributes.any? { |method_attribute| method_attribute.body.is_a?(Symbol) }
      end
    end
  end
end
