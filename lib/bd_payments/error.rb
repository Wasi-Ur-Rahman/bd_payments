# frozen_string_literal: true

module BdPayments
  # The root of every error this gem raises (ADR-0006).
  #
  # Bad arguments raise Ruby's own `ArgumentError` instead: that is a
  # programmer error, deliberately not a {BdPayments::Error}.
  class Error < StandardError
  end
end
