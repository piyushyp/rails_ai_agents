# frozen_string_literal: true

require "json"

module Kit
  # Specs, RuboCop and rails_best_practices in one answer:
  # the gate between two steps of a task.
  class Check
    include Output

    OFFENSE_LIMIT = 20
    DETAIL_LIMIT = 600
    SPEC_PATH = %r{(\A|/)spec/|_spec\.rb(:\d+)?\z}
    RUBY_FILE = /(\.(rb|rake|gemspec)|(\A|\/)(Gemfile|Rakefile))\z/
    HELP = <<~TEXT
      usage: #{BIN} check [path ...]
        path  spec files (file, file:line, directory) go to RSpec; Ruby files and directories go to RuboCop
              no spec path: the whole suite; no path at all: the whole suite and the whole project
      rails_best_practices also runs when its gem is in the Gemfile, with the application's config or the kit's
      default; its warnings in the paths that are not specs count
      output: the `specs` answer, one `rubocop:` line with its offenses, the `practices` answer,
              then `check: pass` or `check: fail`
      brakeman and bundler-audit also run when the application has them: a High-confidence warning or a vulnerable gem fails the check
      exit: 0 all pass, 1 one of them fails or could not run, 2 usage error
      examples:
        #{BIN} check
        #{BIN} check spec/models/user_spec.rb app/models/user.rb
    TEXT

    # After `run`: true when specs and RuboCop both passed.
    attr_reader :passed

    def initialize(out:, runner:, root:)
      @out = out
      @runner = runner
      @root = root
    end

    def run(args)
      return usage(HELP) if args.include?("--help")

      flag = args.find { |arg| arg.start_with?("-") }
      return unknown_flag(flag, "check", []) if flag

      @args_empty = args.empty?
      specs = Specs.new(out: @out, runner: @runner, root: @root)
      spec_paths = args.grep(SPEC_PATH)
      specs.run(spec_paths)
      clean = rubocop(args)
      sound = practices(args - spec_paths)
      secure = security
      # A project without any spec yet has nothing to fail; a named spec path without examples is a mistake.
      green = specs.result == :passed || (specs.result == :empty && spec_paths.empty?)
      @passed = green && clean && sound && secure
      @out.puts "check: #{@passed ? 'pass' : 'fail'}"
      @passed ? 0 : 1
    end

    private

    # brakeman's static findings and bundler-audit's known gem vulnerabilities, when the application has them.
    # Only High-confidence brakeman warnings fail the check; the others are printed for the reviewer.
    def security
      brakeman = if File.exist?(File.join(@root, "bin", "brakeman"))
                   brakeman_passes?
                 else
                   true
                 end
      gemfile = File.join(@root, "Gemfile")
      audit = if File.exist?(gemfile) && File.read(gemfile).include?("bundler-audit")
                bundler_audit_passes?
              else
                true
              end
      brakeman && audit
    end

    def brakeman_passes?
      stdout, stderr, = @runner.call("bin/brakeman", "--no-pager", "--quiet", "--format", "json")
      report = begin
        JSON.parse(stdout)
      rescue JSON::ParserError
        nil
      end
      unless report.is_a?(Hash) && report["warnings"].is_a?(Array)
        @out.puts "error: brakeman did not produce a report"
        @out.puts "detail: #{quote(cause(stdout, stderr, DETAIL_LIMIT))}"
        return false
      end
      warnings = report["warnings"]
      high = warnings.select { |warning| warning["confidence"] == "High" }
      @out.puts "brakeman: #{warnings.length} warning#{'s' unless warnings.length == 1}, #{high.length} high confidence"
      table("high", %w[location warning message], high.first(OFFENSE_LIMIT).map { |warning| ["#{warning['file']}:#{warning['line']}", warning["warning_type"], flatten(warning["message"])] }) unless high.empty?
      high.empty?
    end

    def bundler_audit_passes?
      _stdout, _stderr, ok = @runner.call("bundle", "exec", "bundler-audit", "check")
      @out.puts ok ? "bundler-audit: clean" : "bundler-audit: vulnerable gems, or the check could not run; see bundle exec bundler-audit check"
      ok
    end

    # Spec-only paths have nothing to review. Without the gem the step is skipped, and says so, unless the
    # application has its own config: then it asked for the tool, and a missing gem fails the check.
    def practices(paths)
      return true if paths.empty? && !@args_empty
      return practices_skipped unless Practices.installed?(@root) || Practices.configured?(@root)

      Practices.new(out: @out, runner: @runner, root: @root).run(paths).zero?
    end

    def practices_skipped
      @out.puts "rails_best_practices: skipped, the gem is not in the Gemfile; #{Practices::INSTALL}"
      true
    end

    def rubocop(args)
      paths = args.map { |path| path.sub(/:\d+\z/, "") }.select { |path| path.match?(RUBY_FILE) || File.extname(path).empty? }.uniq
      return skipped if paths.empty? && !args.empty?

      stdout, stderr, = @runner.call("bundle", "exec", "rubocop", "--format", "json", *paths)
      report = parse(stdout) or return no_report(stdout, stderr)
      offenses = report["files"].flat_map { |file| file["offenses"].map { |offense| row(file, offense) } }
      count = report.dig("summary", "inspected_file_count").to_i
      @out.puts "rubocop: #{count} file#{'s' unless count == 1}, #{offenses.length} offense#{'s' unless offenses.length == 1}"
      offense_table(offenses, paths) unless offenses.empty?
      offenses.empty?
    end

    def skipped
      @out.puts "rubocop: skipped, no Ruby file in the paths"
      true
    end

    def parse(text)
      data = JSON.parse(text)
      data if data.is_a?(Hash) && data["files"].is_a?(Array)
    rescue JSON::ParserError
      nil
    end

    def no_report(stdout, stderr)
      detail = cause(stdout, stderr, DETAIL_LIMIT)
      @out.puts "error: rubocop did not produce a report"
      @out.puts "detail: #{quote(detail)}" unless detail.empty?
      @out.puts "help: check that rubocop is in the Gemfile; `bundle exec rubocop` shows the raw output"
      false
    end

    def row(file, offense)
      ["#{file['path']}:#{offense.dig('location', 'line')}", offense["cop_name"], flatten(offense["message"])]
    end

    def offense_table(offenses, paths)
      shown = offenses.first(OFFENSE_LIMIT)
      @out.puts "count: #{shown.length} of #{offenses.length} total" if shown.length < offenses.length
      table("offenses", %w[location cop message], shown)
      fix = ["bundle exec rubocop -a", *paths].join(" ")
      table("help", nil, [["Hand the files to lint-agent, or run `#{fix}` for the safe fixes"]])
    end
  end
end
