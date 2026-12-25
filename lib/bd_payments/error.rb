# frozen_string_literal: true

module BdPayments
  # The root of every error this gem raises (ADR-0006).
  #
  # Bad arguments raise Ruby's own `ArgumentError` instead: that is a
  # programmer error, deliberately not a {BdPayments::Error}.
  #
  # {#message} holds only the operation, the category and the gateway's code.
  # The gateway's own text is in {#gateway_message}: it's free-form and may echo
  # what was sent, so it never reaches a log through the message (ADR-0011).
  class Error < StandardError
    # Codes come from the response body, so only a plain one is printed.
    # Anything else could forge a log line or carry a secret.
    PRINTABLE_CODE = /\A[A-Za-z0-9_-]{1,32}\z/
    private_constant :PRINTABLE_CODE

    # @return [Symbol] what was being done: `:client`, `:grant`, `:refresh`,
    #   `:create`, `:execute` or `:verify`
    attr_reader :operation

    # @return [Symbol, nil] the kind of failure, or nil when no response was
    #   involved
    attr_reader :category

    # @return [String, nil] the gateway's code, exactly as received
    attr_reader :gateway_code

    # @return [String, nil] the gateway's text, exactly as received. Don't log
    #   it without checking what it holds.
    attr_reader :gateway_message

    # @param operation [Symbol]
    # @param category [Symbol, nil]
    # @param gateway_code [String, nil]
    # @param gateway_message [String, nil]
    def initialize(operation:, category: nil, gateway_code: nil, gateway_message: nil)
      @operation = operation
      @category = category
      @gateway_code = gateway_code
      @gateway_message = gateway_message
      super(summary)
    end

    # Whether the same operation may be repeated now, without checking anything
    # first. For Create that means with a new merchant reference (ADR-0002).
    #
    # False unless a subclass says otherwise.
    #
    # @return [Boolean]
    def retryable? = false

    private

    def summary
      details = []
      details << "category: #{category}" if category
      details << "gateway code: #{printable_code}" unless gateway_code.nil?
      details.empty? ? "#{operation} error" : "#{operation} error (#{details.join(", ")})"
    end

    def printable_code
      # ascii_only? comes first: matching a String that isn't valid text raises.
      plain = gateway_code.is_a?(String) && gateway_code.ascii_only? && PRINTABLE_CODE.match?(gateway_code)
      plain ? gateway_code : "[unprintable]"
    end
  end
end
