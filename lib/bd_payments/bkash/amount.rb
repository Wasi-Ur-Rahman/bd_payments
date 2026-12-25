# frozen_string_literal: true

module BdPayments
  module Bkash
    # Money on its way to and from bKash (ADR-0004, ADR-0005). Amounts are
    # BigDecimal inside the gem and text on the wire. Never a Float, never
    # rounded.
    #
    # There is no arithmetic here on purpose. A host can set `BigDecimal.limit`
    # for its whole process, and then even `amount * 100` rounds.
    #
    # @api private
    module Amount
      # Far more than any payment needs: the payments table holds 10 (ADR-0010).
      # Without a limit, `BigDecimal("1e999999999")` would take 1 GB to write out.
      MAX_INTEGER_DIGITS = 15
      TOO_LARGE = 10**MAX_INTEGER_DIGITS

      # Plain digits only: no sign, exponent, comma or space.
      TEXT = /\A[0-9]{1,#{MAX_INTEGER_DIGITS}}(\.[0-9]{1,15})?\z/

      private_constant :MAX_INTEGER_DIGITS, :TOO_LARGE, :TEXT

      # Checks an amount a host passed in.
      #
      # @param value [BigDecimal, Integer, String]
      # @return [BigDecimal] exactly the amount given
      # @raise [ArgumentError] if it isn't a positive amount with at most two
      #   decimals. The message never repeats the value.
      def self.coerce(value)
        amount = to_decimal(value)
        raise ArgumentError, "amount must be a finite number" unless amount.finite?
        raise ArgumentError, "amount must be more than zero" unless amount.positive?
        if amount >= TOO_LARGE
          raise ArgumentError, "amount must have at most #{MAX_INTEGER_DIGITS} digits before the decimal point"
        end
        unless amount.truncate(2) == amount
          raise ArgumentError, "amount must have at most two decimals; it is never rounded"
        end

        amount
      end

      # The text bKash is sent, always with two decimals: `"10.00"`.
      #
      # @param value [BigDecimal, Integer, String] checked by {.coerce} first
      # @return [String]
      # @raise [ArgumentError] see {.coerce}
      def self.to_wire(value)
        whole, decimals = coerce(value).to_s("F").split(".")
        "#{whole}.#{decimals.ljust(2, "0")}"
      end

      # Reads an amount from a response. It answers nil for anything but plain
      # digits, and never raises: money may already have moved (ADR-0001). A JSON
      # number is refused too, because bKash documents amounts as text (U18).
      #
      # @param raw [Object] the field as it came out of the response
      # @return [BigDecimal, nil]
      def self.parse(raw)
        # ascii_only? comes first: matching a String that isn't valid text raises.
        return unless raw.is_a?(String) && raw.ascii_only? && TEXT.match?(raw)

        BigDecimal(raw)
      end

      def self.to_decimal(value)
        case value
        when BigDecimal then value
        when Integer then BigDecimal(value)
        when String
          parse(value) || raise(ArgumentError, "amount must be plain digits such as \"10.50\", with no sign, " \
            "comma or space, and at most #{MAX_INTEGER_DIGITS} digits on each side of the decimal point")
        when Float then raise ArgumentError, "amount can't be a Float: a Float can't hold most amounts exactly"
        else raise ArgumentError, "amount must be a BigDecimal, an Integer or a String, not #{value.class}"
        end
      end
      private_class_method :to_decimal
    end
  end
end
