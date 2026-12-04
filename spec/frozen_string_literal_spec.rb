# frozen_string_literal: true

# CLAUDE.md: `frozen_string_literal: true` in every Ruby file. Standard can't
# enforce it (see .standard.yml), so this does.
RSpec.describe "frozen_string_literal" do
  magic_comment = "# frozen_string_literal: true\n"

  ruby_files = Dir.glob(%w[**/*.rb *.gemspec Gemfile Rakefile bin/*], base: GEM_ROOT)
    .reject { |path| path.start_with?("tmp/", "vendor/", "docs/") }
    .select do |path|
      full = File.join(GEM_ROOT, path)
      File.file?(full) && (!path.start_with?("bin/") || File.foreach(full).first.to_s.match?(/\A#!.*\bruby\b/))
    end

  it "finds the Ruby files to check" do
    expect(ruby_files).to include("lib/bd_payments.rb", "bd_payments.gemspec", "Gemfile", "Rakefile", "bin/console")
  end

  it "opens every Ruby file, after any shebang" do
    missing = ruby_files.reject do |path|
      lines = File.foreach(File.join(GEM_ROOT, path)).first(2)
      lines.shift if lines.first&.start_with?("#!")
      lines.first == magic_comment
    end

    expect(missing).to be_empty
  end
end
