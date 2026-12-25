# frozen_string_literal: true

module BdPayments
  # `execute` was refused before anything was sent, because the payment is too
  # close to its expiry (ADR-0009). No money moved. Expire the payment.
  class PaymentExpiredError < Error
  end
end
