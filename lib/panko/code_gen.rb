# frozen_string_literal: true

# Defines JSON::ParserError, named in valid_json?'s rescue clause.
require "json"
require "oj"

module Panko
  module CodeGen
    # Shared by the generated file banner and the synthetic backtrace path.
    GENERATOR_NAME = "Panko::CodeGen"
  end
end

require_relative "code_gen/errors"
require_relative "code_gen/config"
require_relative "code_gen/descriptor"
require_relative "code_gen/code_builder"
require_relative "code_gen/filter"
require_relative "code_gen/datetime_format"
require_relative "code_gen/date_format"
require_relative "code_gen/active_record/access_classifier"
require_relative "code_gen/validators/callable_arity"
require_relative "code_gen/validators/source_resolution"
require_relative "code_gen/validators/name_uniqueness"
require_relative "code_gen/validators/validator"
require_relative "code_gen/generators/generated_names"
require_relative "code_gen/generators/sink"
require_relative "code_gen/generators/json_sink"
require_relative "code_gen/generators/hash_sink"
require_relative "code_gen/generators/field_walk"
require_relative "code_gen/generators/record_access/generic"
require_relative "code_gen/generators/record_access/specialized"
require_relative "code_gen/generators/cycle_membership"
require_relative "code_gen/generators/descriptor_walk"
require_relative "code_gen/generators/field_index"
require_relative "code_gen/generators/written_ivars"
require_relative "code_gen/generators/release"
require_relative "code_gen/generators/banner"
require_relative "code_gen/generators/class_emitter"
require_relative "code_gen/generators/fanout"
require_relative "code_gen/generator"
require_relative "code_gen/compiler"
require_relative "code_gen/dump"
require_relative "code_gen/writers_pool"

# Internal code generator: turns an immutable Descriptor into a class that
# emits JSON or a Ruby Hash.
module Panko::CodeGen
  # Responds to no Oj callback, so +Oj.sc_parse+ only checks the JSON is valid
  # without building any Ruby objects.
  JSON_NOOP_PARSER = Object.new.freeze

  # Passed positionally: a +mode: :strict+ keyword would allocate a Hash per record.
  JSON_STRICT_PARSE_OPTS = {mode: :strict}.freeze

  def self.strict_parse?(raw)
    Oj.sc_parse(JSON_NOOP_PARSER, raw, JSON_STRICT_PARSE_OPTS)
    true
  rescue Oj::ParseError, EncodingError, JSON::ParserError
    false
  end

  if defined?(Oj::Parser) && Gem::Version.new(Oj::VERSION) >= Gem::Version.new("3.17.8")
    JSON_VALIDATOR = Oj::Parser.new(:validate).tap { |p| p.just_one = true }

    # +Oj::Parser#parse+ freezes any unfrozen String it is given. +from_user+ is true when the
    # caller assigned +raw+, so it is parsed through a copy; database bytes are AR's own.
    def self.valid_json?(raw, from_user = false)
      return false unless raw.is_a?(String)
      # Reject empty, whitespace-only (which Oj::Parser(:validate) accepts and push_json would
      # emit as invalid JSON), and leading whitespace (which just_one = true rejects).
      first_byte = raw.getbyte(0)
      return false if first_byte.nil? || first_byte <= 32

      JSON_VALIDATOR.parse((from_user && !raw.frozen?) ? raw.dup : raw)
      true
    # Oj::Parser raises EncodingError by default, or JSON::ParserError when Oj mimics JSON.
    # Its nesting stack holds 1024 levels; +Oj.sc_parse+ has no limit, so a deeper
    # document is checked there instead of falling back to +null+.
    rescue EncodingError, JSON::ParserError => e
      e.message.start_with?("too deeply nested") && strict_parse?(raw)
    end
  else
    def self.valid_json?(raw, _from_user = false)
      return false unless raw.is_a?(String)
      first_byte = raw.getbyte(0)
      return false if first_byte.nil? || first_byte <= 32

      strict_parse?(raw)
    end
  end

  # Stored JSON text whose typed value is +nil+. With +omit_nil_attributes+ the raw
  # column path skips it, as the typed read of the same column would.
  JSON_NULL_TEXT = /\A\s*null\s*\z/

  # Returns a new Generated Class on every call. Raises CompileError when +descriptor+
  # cannot be compiled, ArgumentError when +output:+ is not +:json+ or +:hash+.
  def self.compile(descriptor, output:, config: Config.new)
    Compiler.new(descriptor, output: output, config: config).compile
  end

  # Writes one file per Descriptor (root at +path:+, children beside it) and returns
  # +path:+. Accepts a public +Panko::Descriptor+ too.
  def self.dump(descriptor, output:, path:, config: Config.new)
    # +defined?+ guard: the engine also loads standalone, without +Panko::Descriptor+.
    if defined?(::Panko::Descriptor) && descriptor.is_a?(::Panko::Descriptor)
      descriptor = SerializerCache.descriptor_for(descriptor.serializer)
    end
    Dump.new(descriptor, output: output, config: config, path: path).dump
  end

  # Hash mode only: converts a value the way Oj +:rails+ mode does in JSON mode (+#as_json+,
  # non-finite Float to nil). Without ActiveSupport there is no +#as_json+, so the value passes raw.
  def self.cast_datetime(value)
    # Runs on many Hash-mode field writes, so types whose +#as_json+ returns self skip the
    # call. Symbol is not one of them: its +#as_json+ is a String.
    case value
    when String, Integer, NilClass, TrueClass, FalseClass then value
    when Float then value.finite? ? value : nil
    else
      value.respond_to?(:as_json) ? value.as_json : value
    end
  end
end
