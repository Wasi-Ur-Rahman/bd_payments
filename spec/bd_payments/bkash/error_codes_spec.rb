# frozen_string_literal: true

# The one table that classifies bKash's codes (ADR-0006). A row with a
# failed_reason lets an Execute free the payable, so a wrong row can charge a
# customer twice. The expected rows are written out again here on purpose.
RSpec.describe BdPayments::Bkash::ErrorCodes do
  table = described_class::TABLE

  expected = {
    transient: %w[503],
    customer_abandoned: %w[2018 2019],
    declined: %w[2009 2010 2011 2013 2014 2015 2016 2017 2023 2037 2038 2045 2057 2058 2059 2071],
    credential: %w[2001 2079],
    configuration: %w[2035 2042 2061 2063 2067 2080 2082],
    validation: %w[
      2002 2004 2005 2006 2007 2008 2025 2026 2028 2031 2047 2048 2049 2065 2072 2073 2075 2076 2077 2078
      2118 3045
    ],
    state_conflict: %w[2034 2056 2062 2068 2069 2117 2119 2127],
    unclear: %w[
      2003 2012 2020 2021 2022 2024 2027 2029 2030 2032 2033 2036 2039 2040 2041 2043 2044 2046 2050 2051
      2052 2053 2054 2055 2060 2064 2066 2074 2081 2116 9999
    ]
  }.freeze

  # Only refusals of the money movement itself (ADR-0006).
  frees_the_payable = {
    "2023" => :insufficient_balance, "2037" => :declined, "2038" => :declined
  }.freeze

  describe "the rows" do
    it "are the 87 documented codes plus 9999 and 3045" do
      research = File.read(File.join(GEM_ROOT, "docs/research/bkash-tokenized-checkout.md"))
      groups = research[/^### 8\.3 Groups$.*?(?=^## )/m]
      documented = groups.scan(/^\| (\d{3,4}) \| [PR] \|/).flatten.uniq

      expect(documented.size).to eq(87)
      expect(table.keys).to match_array(documented + %w[9999 3045])
    end

    expected.each do |category, codes|
      it "classify #{codes.size} codes as #{category}" do
        expect(table.select { |_, row| row.category == category }.keys).to match_array(codes)
      end
    end

    it "let only the listed codes report a payment as failed" do
      expect(table.transform_values(&:failed_reason).compact).to eq(frees_the_payable)
    end

    # The customer enters the wallet, OTP and PIN before Execute is ever sent. If
    # Execute answers with one of these, something is wrong and nothing is proven.
    it "never report failed for a wallet, OTP or PIN code" do
      %w[2009 2010 2011 2013 2014 2015 2016 2017 2018 2019 2045 2057 2058 2059].each do |code|
        expect(table.fetch(code).failed_reason).to be_nil, "#{code} must stay ambiguous"
      end
    end

    # Any of these could mean an earlier Execute went through (ADR-0001).
    it "never report failed for a code that may hide a completed or unclear payment" do
      %w[2062 2068 2117 2003 2020 2024 2056 2060].each do |code|
        expect(table.fetch(code).failed_reason).to be_nil, "#{code} must stay ambiguous"
      end
    end

    it "allow a retry only for 503, the one code whose own text says to try later" do
      expect(table.select { |_, row| row.retryable }.keys).to eq(%w[503])
      expect(table.fetch("503").source).to start_with("https://developer.bka.sh/docs/payment-error-codes ")
    end

    it "claim nothing as verified before a sandbox run has shown it" do
      expect(table.values.map(&:verified).uniq).to eq([false])
    end

    it "keep the 14 refund rows, unused until v0.2 (ADR-0014)" do
      expect(table).to include(*%w[2023 2071 2072 2073 2074 2075 2076 2077 2078 2079 2080 2081 2082 2127])
    end

    it "can't be changed at runtime" do
      expect(table).to be_frozen
      expect(table.keys + table.values).to all(be_frozen)
    end
  end

  describe ".lookup" do
    it "returns the code's row" do
      expect(described_class.lookup("2023")).to have_attributes(
        category: :declined, failed_reason: :insufficient_balance, retryable: false
      )
    end

    # A failed_reason here would turn an unknown outcome into a false "failed".
    # Create may retry it: the customer never got the redirect URL (ADR-0004).
    ["2070", "", " 2023", "2023 ", "2023\n", "٢٠٢٣", 2023, 2023.0, :"2023", nil, ["2023"], {"2023" => 1}].each do |code|
      it "answers unrecognised, never failed, for #{code.inspect}" do
        expect(described_class.lookup(code)).to have_attributes(
          category: :unrecognised, failed_reason: nil, retryable: true, verified: false
        )
      end
    end

    describe "with an overlay for one API version (ADR-0008)" do
      let(:overlay) do
        {"2023" => described_class::Row.new(
          category: :unclear, retryable: false, failed_reason: nil, source: nil, verified: false
        )}
      end

      it "prefers the overlay's row" do
        expect(described_class.lookup("2023", overlay:).category).to eq(:unclear)
      end

      it "falls back to the shared table, then to unrecognised" do
        expect(described_class.lookup("503", overlay:).category).to eq(:transient)
        expect(described_class.lookup("2070", overlay:).category).to eq(:unrecognised)
      end

      it "leaves the shared table alone" do
        described_class.lookup("2023", overlay:)

        expect(described_class.lookup("2023").category).to eq(:declined)
      end
    end
  end

  # Every row checks itself when it's built, overlay rows included, so a bad
  # edit fails when the file loads and not in production.
  describe described_class::Row do
    docs = "https://developer.bka.sh/docs/payment-error-codes (Error Codes › Payment)"
    valid = {category: :declined, retryable: false, failed_reason: :declined, source: nil, verified: false}.freeze

    def row(**changes) = described_class.new(**changes)

    it "accepts a valid row" do
      expect { row(**valid) }.not_to raise_error
      expect { row(**valid, retryable: true, source: docs) }.not_to raise_error
      expect { row(**valid, verified: true, source: "sandbox E4 2027-01-05") }.not_to raise_error
    end

    {
      "a category outside the set" => {category: :weird},
      "a category as a string" => {category: "declined"},
      "unrecognised as a table category" => {category: :unrecognised, failed_reason: nil},
      "a retry with no source" => {retryable: true},
      "a retry with a blank source" => {retryable: true, source: " "},
      "a retryable that isn't true or false" => {retryable: "false"},
      "a verified that isn't true or false" => {verified: nil},
      "a failed_reason that isn't one of ADR-0003's" => {failed_reason: :refused},
      "a failed_reason that belongs to unknown" => {failed_reason: :ambiguous_execute},
      "a source that is only prose" => {source: "the docs"},
      "a docs URL with no section" => {source: "https://developer.bka.sh/docs/payment-error-codes"},
      "a page that isn't bKash's" => {source: "https://developer.bka.sh.evil.example/docs (Error Codes)"},
      "verified with no source" => {verified: true},
      "verified by a docs page" => {verified: true, source: docs},
      "verified by an experiment that doesn't exist" => {verified: true, source: "sandbox E9 2027-01-05"}
    }.each do |what, change|
      it "rejects #{what}" do
        expect { row(**valid, **change) }.to raise_error(ArgumentError)
      end
    end

    (expected.keys - %i[declined customer_abandoned]).each do |category|
      it "rejects a failed_reason on a #{category} row" do
        expect { row(**valid, category:) }.to raise_error(ArgumentError, /failed_reason/)
      end
    end

    it "rejects a row with a field missing" do
      valid.each_key do |field|
        expect { row(**valid.except(field)) }.to raise_error(ArgumentError, /#{field}/)
      end
    end
  end
end
