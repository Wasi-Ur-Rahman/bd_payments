# frozen_string_literal: true

module BdPayments
  # The gateway did not answer in time.
  class TimeoutError < NetworkError
  end
end
