# frozen_string_literal: true

require_relative "lib/bd_payments/version"

Gem::Specification.new do |spec|
  repo = "https://github.com/Wasi-Ur-Rahman/bd_payments"

  spec.name = "bd_payments"
  spec.version = BdPayments::VERSION
  spec.authors = ["Wasi Ur Rahman"]
  spec.license = "MIT"
  spec.homepage = repo

  spec.summary = "One provider-agnostic Ruby API for Bangladeshi payment gateways. Unofficial."
  spec.description = <<~DESCRIPTION
    One provider-agnostic Ruby API for Bangladeshi payment gateways, starting
    with bKash tokenized checkout (API v2). Plain-Ruby core; the Rails layer is
    optional.

    Unofficial. Not affiliated with, endorsed by or supported by bKash Limited.
    bKash is a trademark of its owner. Use at your own risk: check behaviour
    against your merchant agreement and bKash's official documentation, and run
    the go-live checklist before taking real payments.
  DESCRIPTION

  spec.required_ruby_version = ">= 3.3"

  spec.metadata = {
    "rubygems_mfa_required" => "true",
    "source_code_uri" => repo,
    "changelog_uri" => "#{repo}/blob/main/CHANGELOG.md",
    "bug_tracker_uri" => "#{repo}/issues"
  }

  # An explicit allow-list (ADR-0013). Never docs/, spec/, tmp/, fixtures or
  # scripts: anything not matched here stays out of the packaged gem.
  spec.files = Dir.glob(
    %w[
      lib/**/*.rb
      lib/generators/**/templates/**/*
      sig/**/*.rbs
      LICENSE
      README.md
      CHANGELOG.md
    ],
    base: __dir__
  ).select { |file| File.file?(File.join(__dir__, file)) }.sort
  spec.require_paths = ["lib"]

  # Exactly three runtime dependencies (ADR-0013). Development tools go in the
  # Gemfile.
  spec.add_dependency "bigdecimal", ">= 3.1", "< 5"
  spec.add_dependency "faraday", ">= 2.10", "< 3"
  spec.add_dependency "zeitwerk", "~> 2.6"
end
