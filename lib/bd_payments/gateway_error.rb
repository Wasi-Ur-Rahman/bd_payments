# frozen_string_literal: true

module BdPayments
  # The gateway refused a Create, or answered it with something unusable.
  class GatewayError < Error
    # @param retryable [Boolean] the error-table row's answer (ADR-0006). It has no
    #   default, so no caller can allow or forbid a retry by forgetting it.
    # @param attributes see {Error#initialize}
    def initialize(retryable:, **attributes)
      @retryable = retryable
      super(**attributes)
    end

    # Only a Create may be repeated, and only when the caller said exactly `true`.
    #
    # @return [Boolean]
    def retryable? = operation == :create && @retryable == true
  end
end
