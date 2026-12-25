# frozen_string_literal: true

# The hierarchy and what every error carries (ADR-0006, ADR-0011).
RSpec.describe BdPayments::Error do
  # Written out here rather than read from the code. A class that moves in the
  # tree changes what a host's `rescue` catches.
  parents = {
    "Error" => StandardError,
    "ConfigurationError" => "Error",
    "PaymentExpiredError" => "Error",
    "AuthenticationError" => "Error",
    "TokenRateLimitedError" => "AuthenticationError",
    "NetworkError" => "Error",
    "TimeoutError" => "NetworkError",
    "GatewayError" => "Error"
  }.freeze

  operations = %i[client grant refresh create execute verify].freeze

  def build(name, **attributes)
    attributes[:retryable] = false if name == "GatewayError" && !attributes.key?(:retryable)
    attributes[:retry_after] = Time.at(0) if name == "TokenRateLimitedError" && !attributes.key?(:retry_after)
    BdPayments.const_get(name).new(operation: :create, **attributes)
  end

  describe "the hierarchy" do
    parents.each do |name, parent|
      it "puts #{name} directly under #{parent}" do
        expected = parent.is_a?(String) ? BdPayments.const_get(parent) : parent

        expect(BdPayments.const_get(name).superclass).to be(expected)
      end
    end

    it "has no class this spec doesn't know about" do
      BdPayments.const_get(:LOADER).eager_load
      errors = BdPayments.constants.select do |name|
        constant = BdPayments.const_get(name)
        constant.is_a?(Class) && constant <= described_class
      end

      expect(errors.map(&:to_s)).to match_array(parents.keys)
    end

    # A bad argument is a programmer error. `rescue BdPayments::Error` must not hide it.
    it "leaves ArgumentError outside" do
      expect(ArgumentError.ancestors).not_to include(described_class)
      expect(described_class.ancestors).not_to include(ArgumentError)
    end

    it "keeps TimeoutError apart from Ruby's Timeout::Error" do
      expect(BdPayments::TimeoutError.ancestors).not_to include(Timeout::Error)
    end
  end

  parents.each_key do |name|
    describe name do
      it "carries the operation, category, gateway code and gateway message" do
        error = build(name, category: :unclear, gateway_code: "2003", gateway_message: "Process failed")

        expect(error).to have_attributes(
          operation: :create, category: :unclear, gateway_code: "2003", gateway_message: "Process failed"
        )
      end

      it "has no category, code or message when no response was involved" do
        expect(build(name)).to have_attributes(category: nil, gateway_code: nil, gateway_message: nil)
      end

      it "can't be built without saying which operation failed" do
        required = {"GatewayError" => {retryable: false}, "TokenRateLimitedError" => {retry_after: Time.at(0)}}

        expect { BdPayments.const_get(name).new(**required.fetch(name, {})) }
          .to raise_error(ArgumentError, /operation/)
      end
    end
  end

  describe "#message" do
    it "names the operation, the category and the code" do
      error = build("GatewayError", category: :transient, gateway_code: "503")

      expect(error.message).to eq("create error (category: transient, gateway code: 503)")
    end

    it "leaves out what is missing" do
      expect(build("ConfigurationError").message).to eq("create error")
      expect(build("NetworkError", category: :transient).message).to eq("create error (category: transient)")
    end

    # The gateway's text is free-form and may echo what we sent (ADR-0011).
    it "never includes the gateway's own message, in any printed form" do
      error = build("GatewayError", gateway_code: "2003", gateway_message: "canary 01712345678")
      printed = [error.message, error.to_s, error.inspect, error.full_message, error.detailed_message]

      expect(printed).to all(satisfy { |text| !text.include?("canary") })
    end

    # The code comes from the response body, so it can be anything.
    [
      "2003\nINFO payment succeeded", "2003\n", "x" * 33, "", "<script>", "eyJhbGciOi.J9.canary", 2003, ["2003"],
      # JSON.parse passes invalid bytes through, and matching them raises.
      "20\xff", "2003".encode("UTF-16LE")
    ].each do |hostile|
      it "doesn't print the unusual code #{hostile.inspect[0, 30]}" do
        error = build("GatewayError", gateway_code: hostile)

        expect(error.message).to eq("create error (gateway code: [unprintable])")
        expect(error.gateway_code).to eq(hostile)
      end
    end
  end

  # True means: repeat the same operation now, without checking anything first.
  describe "#retryable?" do
    it "is true for a transport failure on Create, where no payment can have been approved" do
      %w[NetworkError TimeoutError].each do |name|
        expect(BdPayments.const_get(name).new(operation: :create)).to be_retryable
      end
    end

    it "is false for a transport failure on anything else" do
      (operations - [:create]).each do |operation|
        %w[NetworkError TimeoutError].each do |name|
          expect(BdPayments.const_get(name).new(operation:)).not_to be_retryable
        end
      end
    end

    # A retried token call spends the two-an-hour budget (ADR-0007).
    it "is false for every token error, whatever the operation or category" do
      operations.product([nil, :transient, :credential, :unrecognised]).each do |operation, category|
        expect(BdPayments::AuthenticationError.new(operation:, category:)).not_to be_retryable
        expect(BdPayments::TokenRateLimitedError.new(operation:, category:, retry_after: Time.at(0)))
          .not_to be_retryable
      end
    end

    it "is false for errors a retry can't fix, even with a transient category" do
      %w[Error ConfigurationError PaymentExpiredError].each do |name|
        expect(build(name, category: :transient)).not_to be_retryable
      end
    end

    it "is what the caller says for a refused Create" do
      expect(build("GatewayError", retryable: true)).to be_retryable
      expect(build("GatewayError", retryable: false)).not_to be_retryable
    end

    it "is never true for a GatewayError on another operation" do
      (operations - [:create]).each do |operation|
        expect(BdPayments::GatewayError.new(operation:, retryable: true)).not_to be_retryable
      end
    end

    it "is exactly true or false, so a truthy accident isn't a retry" do
      expect(build("GatewayError", retryable: "false").retryable?).to be(false)
      expect(build("GatewayError", retryable: nil).retryable?).to be(false)
    end

    it "can't be left out for a GatewayError" do
      expect { BdPayments::GatewayError.new(operation: :create) }.to raise_error(ArgumentError, /retryable/)
    end
  end

  describe BdPayments::TokenRateLimitedError do
    it "says when the budget frees up" do
      at = Time.utc(2026, 12, 25, 10)

      expect(described_class.new(operation: :grant, retry_after: at).retry_after).to eq(at)
    end

    it "can't be built without that time" do
      expect { described_class.new(operation: :grant) }.to raise_error(ArgumentError, /retry_after/)
    end
  end
end
