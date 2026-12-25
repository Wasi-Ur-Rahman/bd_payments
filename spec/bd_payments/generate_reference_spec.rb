# frozen_string_literal: true

require "uri"

# Merchant references (ADR-0002). They appear in callback URLs, so nobody may be
# able to guess one (ADR-0010).
RSpec.describe BdPayments, ".generate_reference" do
  def generate(prefix = "ord") = described_class.generate_reference(prefix:)

  describe "the reference" do
    it "is the prefix, a hyphen and 22 letters or digits" do
      expect(generate("ord")).to match(/\Aord-[A-Za-z0-9]{22}\z/)
    end

    it "is new every time" do
      references = Array.new(10_000) { generate }

      expect(references.uniq.size).to eq(10_000)
    end

    # 22 characters give 131 bits only if all 62 are used, and evenly.
    it "uses all 62 letters and digits evenly" do
      characters = Array.new(10_000) { generate.delete_prefix("ord-") }.join.chars.tally
      average = 220_000 / 62

      expect(characters.keys).to match_array([*"A".."Z", *"a".."z", *"0".."9"])
      expect(characters.values).to all(be_between(average * 8 / 10, average * 12 / 10))
    end

    # Kernel's generator can be predicted from its seed. SecureRandom's can't.
    it "can't be predicted by seeding Ruby's ordinary random numbers" do
      seed = Random.seed
      references = Array.new(2) do
        srand(1)
        generate
      end

      expect(references.uniq.size).to eq(2)
    ensure
      srand(seed)
    end

    it "fits bKash's 255 characters with the longest prefix, and needs no URL escaping" do
      reference = generate("a" * 32)

      expect(reference.length).to eq(55)
      expect(URI.encode_www_form_component(reference)).to eq(reference)
    end
  end

  describe "the prefix" do
    ["a", "ORD", "shop_42", "shop-42", "2026", "-", "_", "a" * 32].each do |prefix|
      it "may be #{prefix.inspect}" do
        expect(generate(prefix)).to start_with("#{prefix}-")
      end
    end

    [
      "", " ", "my shop", " ord", "ord ", "ord\n", "ord\nx", "a" * 33, "<b>", "a>b", "a&b", "a/b", "../x", "a?b", "a%20",
      "a.b", "a+b", "me@example.com", "দোকান", "ordér", "ord\u0000", "ord\xff", "ord".encode("UTF-16LE"),
      nil, :ord, 42, ["ord"], {prefix: "ord"}
    ].each do |prefix|
      it "can't be #{prefix.inspect[0, 40]}" do
        expect { generate(prefix) }.to raise_error(ArgumentError, /prefix/)
      end
    end

    it "has no default, so the host chooses it" do
      expect { described_class.generate_reference }.to raise_error(ArgumentError, /prefix/)
    end

    # Someone may pass a phone number or an email by mistake.
    it "is never repeated in the error" do
      expect { generate("+8801712345678") }
        .to raise_error(ArgumentError) { |error| expect(error.message).not_to include("017") }
    end
  end

  it "keeps its limits out of the public API" do
    expect(described_class.constants.grep(/REFERENCE/)).to be_empty
  end
end
