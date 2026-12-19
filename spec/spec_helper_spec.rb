# frozen_string_literal: true

require "open3"
require "rbconfig"
require "tmpdir"

# The suite's own settings decide whether a green CI run means anything, so
# they're checked by running RSpec on a throwaway spec file with this
# spec_helper. The run happens inside a temporary directory, so its
# .rspec_status never touches ours.
RSpec.describe "spec_helper" do
  def run_rspec(source, ci:)
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "sample_spec.rb"), source)
      command = [
        RbConfig.ruby, "-rbundler/setup", Gem.bin_path("rspec-core", "rspec"),
        "-I", File.join(GEM_ROOT, "lib"),
        "--require", File.join(GEM_ROOT, "spec", "spec_helper.rb"),
        "--format", "progress", "sample_spec.rb"
      ]
      env = {"CI" => (ci ? "true" : nil), "BUNDLE_GEMFILE" => File.join(GEM_ROOT, "Gemfile")}
      output, status = Open3.capture2e(env, *command, chdir: dir)
      [output, status]
    end
  end

  let(:one_focused_one_not) do
    <<~RUBY
      RSpec.describe "sample" do
        fit("focused") { expect(1).to eq(1) }
        it("not focused") { expect(1).to eq(1) }
      end
    RUBY
  end

  it "runs every example on CI, even when a focus tag was committed by mistake" do
    output, status = run_rspec(one_focused_one_not, ci: true)

    expect(status).to be_success, output
    expect(output).to include("2 examples, 0 failures")
  end

  it "still honours focus tags locally" do
    output, status = run_rspec(one_focused_one_not, ci: false)

    expect(status).to be_success, output
    expect(output).to include("1 example, 0 failures")
  end

  it "fails a run that finds no examples, so a broken load can't pass as green" do
    output, status = run_rspec("# no examples here\n", ci: true)

    expect(status).not_to be_success, output
  end
end
