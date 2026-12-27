# frozen_string_literal: true

module Panko::CodeGen
  module Generator
    OUTPUT_MODES = %i[json hash].freeze

    SINKS = {
      json: Generators::JsonSink,
      hash: Generators::HashSink
    }.freeze

    # Every class of one tree must get the same +zoned+, since parents pass it to children.
    def self.sink_for(output, zoned: false)
      sink = SINKS.fetch(output) do
        raise ArgumentError, "unknown output mode #{output.inspect}; must be one of #{OUTPUT_MODES.inspect}"
      end
      sink.new(zoned: zoned)
    end

    def self.emit(descriptor, output:, config:)
      Generators::ClassEmitter.new(sink_for(output, zoned: Generators::RecordAccess::Specialized.zoned?(descriptor))).emit(descriptor, config)
    end
  end
end
