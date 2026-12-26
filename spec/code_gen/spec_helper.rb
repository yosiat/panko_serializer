# frozen_string_literal: true

require "active_record"
require "sqlite3"

# RSpec puts spec/ first on $LOAD_PATH, so a bare `require "spec_helper"` would load Panko's
# helper, which replaces this suite's DB connection and in-memory schema.
$LOAD_PATH.unshift __dir__
$LOAD_PATH.unshift File.expand_path("fixtures/generated", __dir__)
$LOAD_PATH.unshift File.expand_path("fixtures/descriptors", __dir__)

ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")

require "panko/code_gen"

require_relative "support/schema"
require_relative "support/models"
require_relative "support/base_serializer"
require_relative "support/snapshot_matcher"

RSpec.configure do |config|
  config.mock_with :rspec do |mocks|
    mocks.verify_partial_doubles = true
  end

  config.filter_run_when_matching :focus
  config.disable_monkey_patching!
  config.warnings = true
  config.order = :random
  Kernel.srand config.seed

  config.around do |example|
    ActiveRecord::Base.transaction do
      example.run
      raise ActiveRecord::Rollback
    end
  end
end
