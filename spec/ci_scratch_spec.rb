# frozen_string_literal: true

# Scratch spec for #63: proves CI goes red. Reverted before merge.
RSpec.describe "CI scratch" do
  it "fails on purpose" do
    expect(1).to eq(2)
  end
end
