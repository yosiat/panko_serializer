# frozen_string_literal: true

source "https://rubygems.org"

gemspec

# json 3 dropped the quirks_mode option that ActiveSupport's to_json still passes.
gem "json", "< 3"

group :benchmarks do
  gem "stackprof"

  gem "benchmark-ips"
  gem "memory_profiler"

  # Comparison targets for the cross-library benchmark (panko vs competitors).
  gem "oj_serializers"
  gem "alba"
  gem "blueprinter"
end

group :test do
  gem "faker"
  gem "temping"
end

group :development do
  gem "rake"
  gem "rspec", "~> 3.0"
  gem "lefthook"
end

group :development, :test do
  gem "rubocop"

  gem "standard", ">= 1.57"
  gem "standard-performance"
  gem "rubocop-performance"
  gem "rubocop-rspec"
end
