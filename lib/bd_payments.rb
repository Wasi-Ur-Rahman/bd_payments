# frozen_string_literal: true

require "bigdecimal"
require "zeitwerk"

# One provider-agnostic API for Bangladeshi payment gateways.
#
# The core is plain Ruby. The Rails layer is loaded only by
# `require "bd_payments/rails"`.
module BdPayments
  # The core's Zeitwerk loader (ADR-0013). It never loads the Rails layer
  # (`bd_payments/rails`) or the generator (`lib/generators`, templates
  # included): those depend on Rails, and the host opts in to them.
  #
  # The ignored paths are built from the loader's own root, not `__dir__`.
  # `__dir__` resolves symlinks and the loader's root doesn't, so on a gem
  # path reached through a symlink the two differ and the ignores would
  # silently match nothing.
  LOADER = Zeitwerk::Loader.for_gem.tap do |loader|
    lib = loader.dirs.first
    loader.ignore("#{lib}/bd_payments/rails.rb", "#{lib}/bd_payments/rails", "#{lib}/generators")
    loader.setup
  end
  private_constant :LOADER
end
