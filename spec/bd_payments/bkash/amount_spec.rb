# frozen_string_literal: true

# Amounts in and out (ADR-0004, ADR-0005). A Float appears below only as an
# input that must be refused.
RSpec.describe BdPayments::Bkash::Amount do
  # The most integer digits an amount may have, written out here on purpose.
  largest = "9" * 15

  # What a host may pass => what bKash is sent.
  accepted = {
    "20" => "20.00",
    "20.00" => "20.00",
    "16.0" => "16.00",
    "10.500" => "10.50",
    "0.01" => "0.01",
    "007" => "7.00",
    "9999999999.99" => "9999999999.99",
    "#{largest}.99" => "#{largest}.99",
    1 => "1.00",
    1500 => "1500.00",
    largest.to_i => "#{largest}.00",
    BigDecimal(10) => "10.00",
    BigDecimal("10.5") => "10.50",
    BigDecimal("1e3") => "1000.00",
    BigDecimal("0.10") => "0.10"
  }.freeze

  # Text that isn't a plain decimal number, from a host or from bKash.
  malformed = [
    "", " ", " 10", "10 ", "10\n", "\n10", "1 000", "1,000", "1,000.00", "1e3", "2e1", "-1", "-5", "+5", ".5",
    "10.", "10.5.0", "1_000", "0x10", "NaN", "Infinity", "10 BDT", "৳10", "১০", "１０", "10\u0000",
    "20\xff", "20".encode("UTF-16LE"), "9" * 16, "0.#{"0" * 15}1", "1" * 100_000
  ].freeze

  not_amounts = [
    nil, true, :"10", 10.0, 0.1, Rational(1, 2), Rational(10), Complex(10), Float::NAN, Float::INFINITY,
    ["10"], {"amount" => "10"}, Object.new
  ].freeze

  describe ".coerce" do
    accepted.each do |input, wire|
      it "accepts #{input.inspect} exactly" do
        amount = described_class.coerce(input)

        expect(amount).to be_a(BigDecimal)
        expect(amount).to eq(BigDecimal(wire))
      end
    end

    malformed.each do |input|
      it "refuses the text #{input.inspect[0, 40]}" do
        expect { described_class.coerce(input) }.to raise_error(ArgumentError, /amount/)
      end
    end

    not_amounts.each do |input|
      it "refuses #{input.class} #{input.inspect[0, 20]}" do
        expect { described_class.coerce(input) }.to raise_error(ArgumentError, /amount/)
      end
    end

    it "says why a Float is refused" do
      expect { described_class.coerce(10.0) }.to raise_error(ArgumentError, /Float can't hold/)
    end

    ["0", "0.00", 0, BigDecimal(0), BigDecimal("-0")].each do |zero|
      it "refuses zero, given as #{zero.inspect}" do
        expect { described_class.coerce(zero) }.to raise_error(ArgumentError, /more than zero/)
      end
    end

    [-1, BigDecimal("-0.01"), BigDecimal("-10")].each do |negative|
      it "refuses the negative #{negative.inspect}" do
        expect { described_class.coerce(negative) }.to raise_error(ArgumentError, /more than zero/)
      end
    end

    %w[NaN Infinity -Infinity].each do |special|
      it "refuses BigDecimal #{special}" do
        expect { described_class.coerce(BigDecimal(special)) }.to raise_error(ArgumentError, /amount/)
      end
    end

    # Rounding would charge something other than what the host asked for.
    ["10.005", "0.001", "10.999", BigDecimal("10.005"), BigDecimal("1e-20")].each do |input|
      it "refuses #{input.inspect} instead of rounding it" do
        expect { described_class.coerce(input) }.to raise_error(ArgumentError, /two decimals/)
      end
    end

    # BigDecimal("1e999999999") is tiny in memory, but writing it out takes 1 GB.
    # A form field could hold it.
    it "refuses a huge number at once, without writing it out" do
      [10**15, 10**400, BigDecimal("1e15"), BigDecimal("1e999999999")].each do |huge|
        expect { described_class.coerce(huge) }.to raise_error(ArgumentError, /15 digits/)
      end
    end

    it "never repeats the value, which may be anything passed by mistake" do
      expect { described_class.coerce("canary-secret") }
        .to raise_error(ArgumentError) { |error| expect(error.message).not_to include("canary") }
    end
  end

  describe ".to_wire" do
    accepted.each do |input, wire|
      it "writes #{input.inspect} as #{wire}" do
        expect(described_class.to_wire(input)).to eq(wire)
      end
    end

    it "checks what it writes, so nothing unchecked can be sent" do
      [10.0, "10.005", 0, nil, "1,000"].each do |input|
        expect { described_class.to_wire(input) }.to raise_error(ArgumentError, /amount/)
      end
    end

    it "writes every paisa of a taka exactly" do
      written = (1..100).map { |paisa| described_class.to_wire(BigDecimal(paisa) / 100) }

      expect(written).to eq((1..100).map { |paisa| "#{paisa / 100}.#{(paisa % 100).to_s.rjust(2, "0")}" })
    end
  end

  # A host can change how BigDecimal rounds for its whole process.
  describe "with the host's own BigDecimal settings" do
    around do |example|
      limit = BigDecimal.limit(3)
      mode = BigDecimal.mode(BigDecimal::ROUND_MODE)
      BigDecimal.mode(BigDecimal::ROUND_MODE, :up)
      example.run
    ensure
      BigDecimal.limit(limit)
      BigDecimal.mode(BigDecimal::ROUND_MODE, mode)
    end

    it "changes no amount" do
      expect(described_class.to_wire("1234.56")).to eq("1234.56")
      expect(described_class.to_wire(123_456)).to eq("123456.00")
      expect(described_class.parse("1234.56").to_s("F")).to eq("1234.56")
      expect { described_class.to_wire("1234.567") }.to raise_error(ArgumentError, /two decimals/)
    end
  end

  # From a response. It never raises: money may already have moved (ADR-0001).
  describe ".parse" do
    {"20" => "20", "20.00" => "20", "16.0" => "16", "0.01" => "0.01", "10.005" => "10.005", "0" => "0"}
      .each do |input, value|
        it "reads #{input.inspect}" do
          amount = described_class.parse(input)

          expect(amount).to be_a(BigDecimal)
          expect(amount).to eq(BigDecimal(value))
        end
      end

    it "reads the same amount from differently formatted text" do
      expect(%w[20 20.0 20.00].map { |text| described_class.parse(text) }.uniq.size).to eq(1)
    end

    malformed.each do |input|
      it "answers nil for the text #{input.inspect[0, 40]}" do
        expect(described_class.parse(input)).to be_nil
      end
    end

    # bKash types amounts as strings, so a number means an unexpected format (U18).
    (not_amounts + [20, BigDecimal(20)]).each do |input|
      it "answers nil for #{input.class} #{input.inspect[0, 20]}" do
        expect(described_class.parse(input)).to be_nil
      end
    end
  end
end
