# frozen_string_literal: true

require "bigdecimal"
require "securerandom"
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

  # The shortest length that clears 128 bits with 62 characters: 131 bits.
  REFERENCE_RANDOM_LENGTH = 22
  # Keeps a whole reference within 55 characters; bKash allows 255.
  REFERENCE_PREFIX_MAX_LENGTH = 32
  REFERENCE_PREFIX = /\A[A-Za-z0-9_-]{1,#{REFERENCE_PREFIX_MAX_LENGTH}}\z/
  private_constant :REFERENCE_RANDOM_LENGTH, :REFERENCE_PREFIX_MAX_LENGTH, :REFERENCE_PREFIX

  # Makes a new merchant reference that nobody can guess (ADR-0002).
  #
  # Store it before calling Create, use it for one payment only, and make a new
  # one for every retry. It holds only letters, digits, `-` and `_`. Don't rely
  # on its exact format, which may change.
  #
  # @example
  #   BdPayments.generate_reference(prefix: "ord") # => "ord-" and 22 random characters
  #
  # @param prefix [String] 1 to 32 letters, digits, `-` or `_`. Never customer
  #   data such as a phone number: the gateway sees it and shows it in reports.
  # @return [String]
  # @raise [ArgumentError] if the prefix is anything else. The message never
  #   repeats it.
  def self.generate_reference(prefix:)
    # ascii_only? comes first: matching a String that isn't valid text raises.
    unless prefix.is_a?(String) && prefix.ascii_only? && REFERENCE_PREFIX.match?(prefix)
      raise ArgumentError, "prefix must be a String of 1 to #{REFERENCE_PREFIX_MAX_LENGTH} " \
        "letters, digits, hyphens or underscores"
    end

    "#{prefix}-#{SecureRandom.alphanumeric(REFERENCE_RANDOM_LENGTH)}"
  end
end
