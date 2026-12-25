# frozen_string_literal: true

module BdPayments
  module Bkash
    # What each bKash error code means to us (ADR-0006). It's data, so correcting
    # a code is a one-line change. Nothing else in the gem branches on a code.
    #
    # bKash's docs only describe the codes; they don't say how to treat them. So
    # every category is inferred from the description, and `source` is nil, except
    # where a row names one. Nothing has been seen in the sandbox yet, so no row
    # is `verified` (E4 is meant to confirm the declined rows).
    #
    # @api private
    module ErrorCodes
      CATEGORIES = %i[
        declined customer_abandoned credential configuration validation state_conflict transient unclear
      ].freeze

      # The categories whose codes may report a payment as failed.
      FAILING_CATEGORIES = %i[declined customer_abandoned].freeze

      # The reasons that belong to the status `failed` (ADR-0003).
      FAILED_REASONS = %i[
        cancelled declined insufficient_balance expired not_completed_in_window other
      ].freeze

      # A bKash docs page with its section in brackets, or a sandbox experiment
      # from the verification plan. Prose alone isn't evidence.
      DOCS_SOURCE = %r{\Ahttps://developer\.bka\.sh/\S+ \([^)]+\)\z}
      SANDBOX_SOURCE = /\Asandbox E[1-8] \d{4}-\d{2}-\d{2}\z/

      # One code's classification. A row checks itself when it's built, so a bad
      # edit fails as the file loads. Overlay rows get the same checks.
      #
      # - `category`: one of {CATEGORIES}.
      # - `retryable`: whether a Create refused with this code may be repeated at
      #   once. It needs a `source`: a guess can't allow a retry.
      # - `failed_reason`: the reason an Execute reports, or nil when the code
      #   leaves the outcome unknown. It frees the payable (ADR-0002).
      # - `source`: the evidence for this classification, or nil when inferred.
      # - `verified`: whether our own sandbox run has shown it.
      Row = Data.define(:category, :retryable, :failed_reason, :source, :verified) do
        def initialize(category:, retryable:, failed_reason:, source:, verified:)
          problem =
            if !CATEGORIES.include?(category)
              "category must be one of #{CATEGORIES.join(", ")}"
            elsif ![true, false].include?(retryable) || ![true, false].include?(verified)
              "retryable and verified must be true or false"
            elsif source && !DOCS_SOURCE.match?(source) && !SANDBOX_SOURCE.match?(source)
              "source must be a bKash docs URL with its section, or a sandbox experiment with its date"
            elsif retryable && !source
              "retryable needs a source"
            elsif failed_reason && !FAILED_REASONS.include?(failed_reason)
              "failed_reason must be one of #{FAILED_REASONS.join(", ")}"
            elsif failed_reason && !FAILING_CATEGORIES.include?(category)
              "failed_reason is only for #{FAILING_CATEGORIES.join(" and ")} rows"
            elsif verified && !SANDBOX_SOURCE.match?(source.to_s)
              "verified needs a sandbox experiment as its source"
            end
          raise ArgumentError, problem if problem

          super
        end
      end

      # The answer for a code that isn't in the table. An Execute stays `unknown`.
      # A Create may be repeated, because the customer never got the redirect URL
      # (ADR-0004). It isn't a {Row}, so no table can hold one.
      Unrecognised = Data.define(*Row.members)
      UNRECOGNISED = Unrecognised.new(
        category: :unrecognised, retryable: true, failed_reason: nil, source: nil, verified: false
      )

      PAYMENT_CODES = "https://developer.bka.sh/docs/payment-error-codes (Error Codes › Payment)"

      def self.row(category, retryable: false, failed_reason: nil, source: nil, verified: false)
        Row.new(category:, retryable:, failed_reason:, source:, verified:)
      end
      private_class_method :row

      # The 87 documented codes, plus two seen only in bKash's samples. The refund
      # codes are unused until v0.2 (ADR-0014). Meanings are paraphrased; the
      # research (docs/research/bkash-tokenized-checkout.md, 8.3) has the pages.
      TABLE = {
        # A later attempt may succeed; the code's own text says so.
        "503" => row(:transient, retryable: true, source: PAYMENT_CODES), # system is down for maintenance

        # The customer didn't finish in time.
        "2018" => row(:customer_abandoned, failed_reason: :cancelled), # OTP entry window ran out
        "2019" => row(:customer_abandoned, failed_reason: :cancelled), # PIN entry window ran out

        # The customer's account or the business rules refused it.
        "2009" => row(:declined, failed_reason: :declined), # wallet not valid
        "2010" => row(:declined, failed_reason: :declined), # OTP not valid
        "2011" => row(:declined, failed_reason: :declined), # PIN not valid
        "2013" => row(:declined, failed_reason: :declined), # resend limit reached
        "2014" => row(:declined, failed_reason: :declined), # wrong PIN
        "2015" => row(:declined, failed_reason: :declined), # too many wrong PIN attempts
        "2016" => row(:declined, failed_reason: :declined), # wrong verification code
        "2017" => row(:declined, failed_reason: :declined), # too many wrong verification attempts
        "2023" => row(:declined, failed_reason: :insufficient_balance), # insufficient balance
        "2037" => row(:declined, failed_reason: :declined), # debit party's account state forbids the transaction
        "2038" => row(:declined, failed_reason: :declined), # debit party's identity tag forbids the transaction
        "2045" => row(:declined, failed_reason: :declined), # customer's mobile number (MSISDN) doesn't exist
        "2057" => row(:declined, failed_reason: :declined), # not a bKash account
        "2058" => row(:declined, failed_reason: :declined), # not a customer wallet
        "2059" => row(:declined, failed_reason: :declined), # repeated OTP request in one session refused
        "2071" => row(:declined), # refund past the allowed number of days

        # The merchant's credentials were refused.
        "2001" => row(:credential), # app key not valid
        "2079" => row(:credential), # app token not valid

        # The merchant account has to be fixed.
        "2035" => row(:configuration), # reversal failed: initiator lacks permission
        "2042" => row(:configuration), # same as 2035 (duplicate wording)
        "2061" => row(:configuration), # only the party that started the agreement or payment may do this
        "2063" => row(:configuration), # mode doesn't match the request data
        "2067" => row(:configuration), # permission not valid
        "2080" => row(:configuration), # identity not permitted to initiate this
        "2082" => row(:configuration), # merchant not permitted to initiate this

        # The request's own data was refused.
        "2002" => row(:validation), # payment ID not valid
        "2004" => row(:validation), # firstPaymentDate not valid
        "2005" => row(:validation), # frequency not valid
        "2006" => row(:validation), # amount not valid
        "2007" => row(:validation), # currency not valid
        "2008" => row(:validation), # intent not valid
        "2025" => row(:validation), # request body not valid
        "2026" => row(:validation), # reversal amount exceeds the original
        "2028" => row(:validation), # reversal failed: transaction serial number not found
        "2031" => row(:validation), # merchant invoice number not valid
        "2047" => row(:validation), # TLV data badly formatted
        "2048" => row(:validation), # payer reference not valid
        "2049" => row(:validation), # merchant callback URL not valid
        "2065" => row(:validation), # mandatory field missing
        "2072" => row(:validation), # refund amount not valid
        "2073" => row(:validation), # SKU not valid
        "2075" => row(:validation), # SKU too long
        "2076" => row(:validation), # reason too long
        "2077" => row(:validation), # transaction ID not valid
        "2078" => row(:validation), # reason not valid
        "2118" => row(:validation), # platform value not valid
        "3045" => row(:validation), # transaction ID not valid, seen only in a refund sample (C11)

        # The payment is not in the expected state. 2062, 2068 and 2117 can mean that an
        # earlier Execute went through, so none of these ever reports failed (U13).
        "2034" => row(:state_conflict), # can't reverse: already reversed
        "2056" => row(:state_conflict), # payment state not valid
        "2062" => row(:state_conflict), # payment already completed
        "2068" => row(:state_conflict), # transaction already completed
        "2069" => row(:state_conflict), # transaction already cancelled
        "2117" => row(:state_conflict), # payment execution already completed
        "2119" => row(:state_conflict), # authorized payment already processed
        "2127" => row(:state_conflict), # transaction not completed yet

        # The code alone doesn't say what happened.
        "2003" => row(:unclear), # processing failed
        "2012" => row(:unclear), # receiver mobile number not valid
        "2020" => row(:unclear), # exception occurred
        "2021" => row(:unclear), # mandate ID not valid
        "2022" => row(:unclear), # mandate doesn't exist
        "2024" => row(:unclear), # exception occurred (same wording as 2020)
        "2027" => row(:unclear), # mandate already exists for this payer reference
        "2029" => row(:unclear), # duplicate for all transactions
        "2030" => row(:unclear), # mandate request type not valid
        "2032" => row(:unclear), # transfer type not valid
        "2033" => row(:unclear), # transaction not found
        "2036" => row(:unclear), # direct-debit mandate not active
        "2039" => row(:unclear), # credit party's account state forbids the transaction
        "2040" => row(:unclear), # credit party's identity tag forbids the transaction
        "2041" => row(:unclear), # credit party's identity state doesn't support the service
        "2043" => row(:unclear), # subscriber's security credential incorrect
        "2044" => row(:unclear), # identity not subscribed to a product with this service, or not active
        "2046" => row(:unclear), # identity not subscribed to a product with the requested service
        "2050" => row(:unclear), # agreement already exists between payer and merchant
        "2051" => row(:unclear), # agreement ID not valid
        "2052" => row(:unclear), # agreement incomplete
        "2053" => row(:unclear), # agreement already cancelled
        "2054" => row(:unclear), # prerequisite for executing the agreement not met
        "2055" => row(:unclear), # agreement state not valid
        "2060" => row(:unclear), # prerequisite for executing the payment not met
        "2064" => row(:unclear), # product mode currently unavailable
        "2066" => row(:unclear), # agreement not shared with another merchant
        "2074" => row(:unclear), # transaction can't be reversed
        "2081" => row(:unclear), # debit or credit party's identity state forbids the transaction
        "2116" => row(:unclear), # agreement execution already completed
        "9999" => row(:unclear) # generic failure, seen only in token samples (C11)
      }.freeze

      # Strict on purpose: only the exact string matches. A number, or a code with
      # a space around it, is unrecognised, so an odd response can't report a
      # payment as failed.
      #
      # @param code [Object] the code as it came out of the response
      # @param overlay [Hash{String => Row}] one API version's differences from the
      #   shared table (ADR-0008). v2 has none.
      # @return [Row, Unrecognised]
      def self.lookup(code, overlay: {})
        overlay.fetch(code) { TABLE.fetch(code, UNRECOGNISED) }
      end

      private_constant :CATEGORIES, :FAILING_CATEGORIES, :FAILED_REASONS, :DOCS_SOURCE, :SANDBOX_SOURCE,
        :PAYMENT_CODES
    end
  end
end
