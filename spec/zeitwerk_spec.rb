# frozen_string_literal: true

require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"

# Loading (ADR-0013): every core file must match its constant, and the core
# loader must never touch the Rails layer or the generator.
RSpec.describe "Zeitwerk loading" do
  it "eager-loads every core file" do
    loader = BdPayments.const_get(:LOADER)

    expect { loader.eager_load(force: true) }.not_to raise_error
  end

  it "keeps its loader out of the public API" do
    expect { BdPayments::LOADER }.to raise_error(NameError, /private constant/)
  end

  # The Rails layer and the generator don't exist yet. A copy of lib/ gets
  # stand-ins that raise when loaded, which proves the ignore rules work
  # before any real file lands there. The copy is eager-loaded in a fresh
  # process, so this suite's own loader is never involved.
  describe "the Rails layer and the generator" do
    stand_ins = %w[
      bd_payments/rails.rb
      bd_payments/rails/railtie.rb
      generators/bd_payments/install/install_generator.rb
      generators/bd_payments/install/templates/payment.rb
    ]

    def eager_load_copy(via_symlink:)
      Dir.mktmpdir("bd_payments-loader") do |dir|
        FileUtils.mkdir(File.join(dir, "real"))
        FileUtils.cp_r(File.join(GEM_ROOT, "lib"), File.join(dir, "real"))
        yield File.join(dir, "real", "lib")

        File.symlink(File.join(dir, "real"), File.join(dir, "link")) if via_symlink
        lib = File.join(dir, via_symlink ? "link" : "real", "lib")
        script = 'require ARGV[0]; BdPayments.const_get(:LOADER).eager_load(force: true); print "ok"'

        Open3.capture3(
          RbConfig.ruby, "-rbundler/setup", "-e", script, File.join(lib, "bd_payments.rb"),
          chdir: GEM_ROOT
        )
      end
    end

    def add_stand_ins(lib, paths)
      paths.each do |path|
        FileUtils.mkdir_p(File.dirname(File.join(lib, path)))
        File.write(File.join(lib, path), "raise #{"core loader loaded #{path}".inspect}\n")
      end
    end

    it "are ignored by the core loader, templates included" do
      stdout, stderr, status = eager_load_copy(via_symlink: false) { |lib| add_stand_ins(lib, stand_ins) }

      expect(stderr).not_to match(/zeitwerk|core loader loaded/i)
      expect([status.success?, stdout]).to eq([true, "ok"])
    end

    # Installed gems can sit behind a symlink (a shared bundle directory, a
    # container volume). The ignores must still match there.
    it "are ignored when the gem is loaded through a symlink" do
      stdout, stderr, status = eager_load_copy(via_symlink: true) { |lib| add_stand_ins(lib, stand_ins) }

      expect(stderr).not_to match(/zeitwerk|core loader loaded/i)
      expect([status.success?, stdout]).to eq([true, "ok"])
    end
  end
end
