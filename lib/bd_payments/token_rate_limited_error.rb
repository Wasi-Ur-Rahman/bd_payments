# frozen_string_literal: true

module BdPayments
  # The token budget for this hour is spent, so no token call was sent (ADR-0007).
  class TokenRateLimitedError < AuthenticationError
    # @return [Time] when the budget allows the next token call
    attr_reader :retry_after

    # @param retry_after [Time]
    # @param attributes see {Error#initialize}
    def initialize(retry_after:, **attributes)
      @retry_after = retry_after
      super(**attributes)
    end
  end
end
