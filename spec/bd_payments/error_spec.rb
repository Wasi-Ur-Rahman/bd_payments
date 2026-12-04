# frozen_string_literal: true

RSpec.describe BdPayments::Error do
  it "is a StandardError, so a plain rescue catches it (ADR-0006)" do
    expect(described_class.superclass).to be(StandardError)
  end
end
