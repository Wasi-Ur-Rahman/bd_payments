# frozen_string_literal: true

require "webmock/rspec"
require "bd_payments"

# No spec talks to a real server, not even localhost (CLAUDE.md, ADR-0012).
# The opt-in live sandbox suite will lift this explicitly, on its own.
WebMock.disable_net_connect!

GEM_ROOT = File.expand_path("..", __dir__)

RSpec.configure do |config|
  config.example_status_persistence_file_path = ".rspec_status"
  config.disable_monkey_patching!
  config.expect_with(:rspec) { |c| c.syntax = :expect }
  # Focus tags help locally. On CI (which sets CI=true) a focus tag committed
  # by mistake would make a green build that skipped nearly everything, so CI
  # always runs the whole suite.
  config.filter_run_when_matching :focus unless ENV["CI"]
  # A run that loads no examples, say after a broken require, must not pass.
  config.fail_if_no_examples = true
  config.order = :random
  Kernel.srand config.seed
end
