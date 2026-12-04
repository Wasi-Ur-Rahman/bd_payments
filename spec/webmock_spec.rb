# frozen_string_literal: true

require "faraday"
require "net/http"

# No spec may reach a real server (CLAUDE.md, ADR-0012). Port 9 on the
# loopback address is the discard port, so even without WebMock these
# requests would never leave the machine.
RSpec.describe "WebMock" do
  let(:url) { "http://127.0.0.1:9/" }

  it "blocks real HTTP through Net::HTTP, localhost included" do
    expect { Net::HTTP.get(URI(url)) }.to raise_error(WebMock::NetConnectNotAllowedError)
  end

  it "blocks real HTTP through Faraday's default adapter" do
    expect { Faraday.new(url).get("/") }.to raise_error(WebMock::NetConnectNotAllowedError)
  end
end
