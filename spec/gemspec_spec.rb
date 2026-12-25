# frozen_string_literal: true

# The packaged gem's shape (ADR-0013). The patterns below are written out
# again here on purpose, rather than read from the gemspec, so that a change
# to the gemspec can't quietly widen what ships.
RSpec.describe "bd_payments.gemspec" do
  subject(:gemspec) { Gem::Specification.load(File.join(GEM_ROOT, "bd_payments.gemspec")) }

  allow_list = %w[
    lib/**/*.rb
    lib/generators/**/templates/**/*
    sig/**/*.rbs
    LICENSE
    README.md
    CHANGELOG.md
  ].freeze

  let(:disclaimer) do
    "Unofficial. Not affiliated with, endorsed by or supported by bKash Limited. " \
      "bKash is a trademark of its owner. Use at your own risk: check behaviour " \
      "against your merchant agreement and bKash's official documentation, and run " \
      "the go-live checklist before taking real payments."
  end

  it "loads" do
    expect(gemspec).to be_a(Gem::Specification)
    expect(gemspec.name).to eq("bd_payments")
  end

  describe "runtime dependencies" do
    it "are exactly bigdecimal (>= 3.1, < 5), faraday (>= 2.10, < 3) and zeitwerk (~> 2.6)" do
      runtime = gemspec.runtime_dependencies.to_h do |dep|
        [dep.name, dep.requirement.as_list.sort]
      end

      expect(runtime).to eq(
        "bigdecimal" => ["< 5", ">= 3.1"],
        "faraday" => ["< 3", ">= 2.10"],
        "zeitwerk" => ["~> 2.6"]
      )
    end
  end

  it "requires Ruby >= 3.3" do
    expect(gemspec.required_ruby_version).to eq(Gem::Requirement.new(">= 3.3"))
  end

  describe "spec.files" do
    it "matches only the allow-list patterns" do
      outside = gemspec.files.reject do |file|
        allow_list.any? { |pattern| File.fnmatch?(pattern, file, File::FNM_PATHNAME) }
      end

      expect(outside).to be_empty
    end

    it "includes the core entry point, the licence, the README and the changelog" do
      expect(gemspec.files).to include(
        "lib/bd_payments.rb", "lib/bd_payments/version.rb", "lib/bd_payments/error.rb",
        "LICENSE", "README.md", "CHANGELOG.md"
      )
    end

    it "leaves out docs, specs, tmp, fixtures, scripts and build files" do
      forbidden = %r{\A(docs|spec|tmp|script|bin|\.github)/|fixtures?/|cassettes?/|\A(Gemfile|Rakefile|\.)}

      expect(gemspec.files.grep(forbidden)).to be_empty
    end
  end

  describe "metadata" do
    it "requires MFA for pushes" do
      expect(gemspec.metadata["rubygems_mfa_required"]).to eq("true")
    end

    it "links the changelog, the source code and the bug tracker" do
      repo = "https://github.com/Wasi-Ur-Rahman/bd_payments"

      expect(gemspec.metadata).to include(
        "changelog_uri" => "#{repo}/blob/main/CHANGELOG.md",
        "source_code_uri" => repo,
        "bug_tracker_uri" => "#{repo}/issues"
      )
    end
  end

  it "carries the Unofficial disclaimer in its description" do
    expect(gemspec.description.split.join(" ")).to include(disclaimer)
  end

  it "is MIT licensed" do
    expect(gemspec.licenses).to eq(["MIT"])
  end
end
