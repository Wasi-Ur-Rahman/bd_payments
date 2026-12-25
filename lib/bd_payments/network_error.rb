# frozen_string_literal: true

module BdPayments
  # The request failed in transport: no connection, a reset, a TLS failure.
  # Raised for Create and token calls only. `execute` and `verify` return an
  # `unknown` result instead (ADR-0006).
  class NetworkError < Error
    # True for Create only. The customer never got the redirect URL, so a payment
    # that was created anyway cannot be paid (ADR-0001). A token call is never
    # retried (ADR-0007).
    #
    # @return [Boolean]
    def retryable? = operation == :create
  end
end
