# frozen_string_literal: true

module BdPayments
  # Getting a token failed, or the gateway refused the credentials.
  #
  # Never {#retryable?}: each token call counts against a limit of two an hour,
  # so retrying could block the merchant (ADR-0007).
  class AuthenticationError < Error
  end
end
