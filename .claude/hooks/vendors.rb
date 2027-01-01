#!/usr/bin/env ruby
# frozen_string_literal: true

# Brings the third-party material listed in .claude/vendors.yaml into this project. Ruby standard library only.
#
#   ruby .claude/hooks/vendors.rb [status]   show each repository and skill, change nothing (default)
#   ruby .claude/hooks/vendors.rb sync       clone what is missing, move to the pinned commit when it changed,
#                                            link the enabled skills, remove links no longer enabled
#   ruby .claude/hooks/vendors.rb check      like status, without network or changes; exit 1 on anything off
#   ruby .claude/hooks/vendors.rb session    sync for the SessionStart hook: the same lists for Claude and, when
#                                            something failed, one line for the person; always exit 0
#
# Exit codes: 0 ok, 1 something missing, failed, not linked, stale or wrong, 2 usage error.
# Rules: .claude/rules/vendors.md. Entries: .claude/vendors.yaml.

require "json"
require "stringio"
require "yaml"
require "open3"
require "fileutils"
require "pathname"

class Vendors
  NAME = /\A[a-z0-9][a-z0-9_-]*\z/
  SHA = /\A[0-9a-f]{40}\z/
  URL = %r{\A(https://|ssh://|git@|file://)}
  LICENCE = /\A(?:[A-Z]+_)?(?:LICEN[CS]E|COPYING)(?:\.\w+)?\z/i
  STAGES = %w[plan implement review].freeze
  COMMANDS = %w[status sync check].freeze
  USABLE = %w[ok cloned updated].freeze
  TO_SYNC = ["missing", "outdated", "not linked", "stale"].freeze
  LINK_PREFIX = "vendor--"
  VENDOR_KEYS = %w[url ref paths use].freeze
  SKILL_KEYS = %w[url ref path enable use off].freeze
  TANDEM_KEYS = %w[mode stage read when].freeze
  INJECT_KEYS = %w[mode parts when].freeze
  HELP = <<~TEXT
    usage: ruby .claude/hooks/vendors.rb [status|sync|check]
      status  show each repository and skill, change nothing (default)
      sync    clone what is missing, move to the pinned commit when it changed, link the enabled skills
      check   like status, without network or changes; exit 1 when anything is missing or not linked
  TEXT

  def initialize(root: File.expand_path("..", __dir__), out: $stdout)
    @root = root
    @out = out
    @label = File.basename(root)
  end

  def run(argv)
    return usage_error("unexpected arguments: #{argv.drop(1).join(' ')}") if argv.length > 1

    command = argv.first || "status"
    return help if %w[--help -h].include?(command)
    return usage_error("unknown command #{command}") unless COMMANDS.include?(command)

    config = load_config
    return 1 if config.nil?

    vendors, skills, problems = validate(*config)
    if vendors.empty? && skills.empty? && problems.empty?
      @out.puts "vendors: 0 listed in #{@label}/vendors.yaml"
      return 0
    end

    sync = command == "sync"
    rows = vendors.merge(skills).map do |name, spec|
      current = state(name, spec, sync: sync)
      licence = File.directory?(dir(name)) ? (licence_of(dir(name)) || "NONE FOUND") : "-"
      [name, vendors.key?(name) ? "reference" : "skills", spec["ref"][0, 7], current, licence]
    end
    states = rows.map { |row| row[3] }
    usable = rows.select { |row| USABLE.include?(row[3]) }
    usable.each { |row| problems << "#{row[0]}: no licence file; clear the use before it is used" if row[4] == "NONE FOUND" }
    usable_vendors = vendors.slice(*usable.map(&:first))
    problems += read_problems(usable_vendors)

    skill_rows, link_problems = link_skills(skills, write: sync, check: command == "check")
    problems += link_problems
    apply = apply_rows(usable_vendors)

    table("vendors", %w[name kind ref state licence], rows)
    table("skills", %w[name repo state], skill_rows) unless skill_rows.empty?
    table("apply", %w[vendor stage when read], apply) unless apply.empty?
    table("problems", nil, problems.map { |line| [line] }) unless problems.empty?
    hints(states + skill_rows.map { |row| row[2] }, apply)

    bad = %w[failed modified]
    bad += %w[missing outdated] if command == "check"
    problems.empty? && (states & bad).empty? ? 0 : 1
  end

  # Entries that say how they are used. An entry that does not is named as a problem and is neither cloned nor linked.
  def validate(vendors, skills)
    problems, seen, ok_vendors, ok_skills = [], {}, {}, {}
    vendors.each do |name, spec|
      problem = name_problem(name, seen) || vendor_problem(spec)
      if problem then problems << "#{name}: #{problem}" else ok_vendors[name] = spec end
    end
    skills.each do |name, spec|
      spec = normalize(spec)
      problem = name_problem(name, seen) || skill_problem(spec)
      if problem then problems << "#{name}: #{problem}" else ok_skills[name] = spec end
    end
    [ok_vendors, ok_skills, problems]
  end

  # Enabled skills are linked into .claude/skills/vendor--<skill>. A framework skill's name is never taken over.
  # Returns the rows (name, repo, state) and the problems; writes links only when write is true.
  def link_skills(skills, write: false, check: false)
    FileUtils.mkdir_p(skills_dir) if write
    rows, problems, wanted = [], [], {}
    own = own_skill_names
    skills.each do |repo, spec|
      base = File.join(dir(repo), spec.fetch("path", "."))
      cloned = File.directory?(base)
      if cloned
        upstream = Dir.glob(File.join(base, "*", "SKILL.md")).map { |p| File.basename(File.dirname(p)) }.sort
        (upstream - spec["enable"] - (spec["off"] || {}).keys).each do |name|
          @out.puts "NEW upstream skill #{repo}/#{name}: not enabled; review it, then add it to enable or off"
        end
      end
      spec["enable"].each do |name|
        unless cloned
          rows << [name, repo, "not cloned"]
          next
        end
        src = File.join(base, name)
        unless File.exist?(File.join(src, "SKILL.md"))
          rows << [name, repo, "not upstream"]
          problems << "#{repo}/#{name}: enabled but not found upstream"
          next
        end
        skill_name = frontmatter_name(src) || name
        link = LINK_PREFIX + name
        if own.include?(skill_name)
          rows << [name, repo, "blocked"]
          problems << "#{repo}/#{name}: '#{skill_name}' is a framework skill's name; not linked"
          next
        end
        if wanted.key?(link)
          rows << [name, repo, "blocked"]
          problems << "#{repo}/#{name}: also enabled from #{wanted[link][:repo]}; not linked"
          next
        end
        target = Pathname.new(src).relative_path_from(Pathname.new(skills_dir)).to_s
        wanted[link] = { name: name, repo: repo, target: target }
      end
    end

    wanted.each do |link, want|
      path = File.join(skills_dir, link)
      state = if File.symlink?(path)
                File.readlink(path) == want[:target] ? "linked" : "not linked"
              elsif File.exist?(path)
                "blocked"
              else
                "not linked"
              end
      case state
      when "blocked"
        problems << "skills/#{link} is not a link of this tool; left alone"
      when "not linked"
        if write
          File.unlink(path) if File.symlink?(path)
          File.symlink(want[:target], path)
          state = "linked"
        elsif check
          problems << "skills/#{link} not linked; run sync"
        end
      end
      rows << [want[:name], want[:repo], state]
    end

    Dir.glob(File.join(skills_dir, "#{LINK_PREFIX}*")).each do |path|
      link = File.basename(path)
      next if wanted.key?(link) || !File.symlink?(path)

      if write
        File.unlink(path)
        @out.puts "unlinked skills/#{link} (no longer enabled)"
      else
        rows << [link.delete_prefix(LINK_PREFIX), "-", "stale"]
        problems << "skills/#{link} is stale: no longer enabled; run sync" if check
      end
    end
    [rows, problems]
  end

  private

  def help
    @out.puts HELP
    0
  end

  def usage_error(message)
    @out.puts "error: #{message}"
    @out.puts HELP
    2
  end

  def config_error(message)
    @out.puts "error: #{message}"
    @out.puts "help: fix #{@label}/vendors.yaml, then run 'ruby #{@label}/hooks/vendors.rb sync'"
    nil
  end

  def dir(name)
    File.join(@root, "vendors", name)
  end

  def skills_dir
    File.join(@root, "skills")
  end

  def load_config
    data = YAML.safe_load_file(File.join(@root, "vendors.yaml")) || {}
    return config_error("#{@label}/vendors.yaml must be a mapping with vendors: and skills:") unless data.is_a?(Hash)

    vendors = data.fetch("vendors", nil) || {}
    skills = data.fetch("skills", nil) || {}
    return config_error("vendors and skills must be mappings") unless vendors.is_a?(Hash) && skills.is_a?(Hash)

    [vendors, skills]
  rescue Errno::ENOENT
    config_error("#{@label}/vendors.yaml not found")
  rescue Psych::Exception => e
    config_error("#{@label}/vendors.yaml is not valid YAML (#{e.message})")
  end

  def name_problem(name, seen)
    return "the name must be lowercase letters, digits, - or _" unless name.to_s.match?(NAME)
    return "the name is listed twice in vendors.yaml" if seen[name]

    seen[name] = true
    nil
  end

  def vendor_problem(spec)
    return "must be a mapping of url, ref, paths and use" unless spec.is_a?(Hash)
    return "apply: is replaced by use:, one item per way the repository is used" if spec.key?("apply")
    unknown = spec.keys - VENDOR_KEYS
    return "unknown key #{unknown.join(', ')}" unless unknown.empty?
    return "paths must be a list" if spec.key?("paths") && !spec["paths"].is_a?(Array)

    source_problem(spec) || tandem_problem(spec["use"])
  end

  def skill_problem(spec)
    return "must be a mapping of url, ref, path, enable, use and off" unless spec.is_a?(Hash)
    unknown = spec.keys - SKILL_KEYS
    return "unknown key #{unknown.join(', ')}" unless unknown.empty?
    return "path must stay inside the repository" if spec["path"] && escapes?(spec["path"])

    source_problem(spec) || enable_problem(spec["enable"]) || inject_problem(spec) || off_problem(spec["off"], spec["enable"])
  end

  def source_problem(spec)
    return "url and ref are required" unless spec["url"] && spec["ref"]
    return "url must start with https://, ssh:// or git@" unless spec["url"].to_s.match?(URL)
    return "ref must be a full 40-character commit SHA, not a branch or tag" unless spec["ref"].to_s.match?(SHA)

    nil
  end

  def tandem_problem(use)
    return "use: needs at least one item" unless use.is_a?(Array) && !use.empty?

    use.each do |item|
      return "use: each item is a mapping of mode, stage, read and when" unless item.is_a?(Hash)
      return "use: mode must be tandem; the agent reads the file, a vendor is never linked" unless item["mode"] == "tandem"
      return "use: stage must be one of #{STAGES.join(', ')}" unless STAGES.include?(item["stage"])
      return "use: read must name a file or folder in the repository" unless text?(item["read"]) && !escapes?(item["read"])
      return "use: when must say the work it is for" unless text?(item["when"])
      return "use: unknown key #{(item.keys - TANDEM_KEYS).join(', ')}" unless (item.keys - TANDEM_KEYS).empty?
    end
    nil
  end

  def enable_problem(enable)
    return "enable: a list of skill folder names" unless enable.is_a?(Array) && !enable.empty?
    return "enable: #{enable.inspect} has a name that is not a skill folder name" unless enable.all? { |n| n.is_a?(String) && n.match?(NAME) }
    return "enable: lists a skill twice" unless enable.uniq.size == enable.size

    nil
  end

  def inject_problem(spec)
    use = spec["use"]
    return "use: needs at least one item" unless use.is_a?(Array) && !use.empty?

    covered = []
    use.each do |item|
      return "use: each item is a mapping of mode, parts and when" unless item.is_a?(Hash)
      return "use: mode must be inject; the skill is linked into .claude/skills" unless item["mode"] == "inject"
      return "use: when must say the work it is for" unless text?(item["when"])
      return "use: unknown key #{(item.keys - INJECT_KEYS).join(', ')}" unless (item.keys - INJECT_KEYS).empty?

      parts = item["parts"] == "all" ? spec["enable"] : item["parts"]
      return "use: parts must be all or a list of enabled skills" unless parts.is_a?(Array) && (parts - spec["enable"]).empty?

      covered.concat(parts)
    end
    missing = spec["enable"] - covered
    missing.empty? ? nil : "enabled but no use item takes it: #{missing.join(', ')}"
  end

  def off_problem(off, enable)
    return nil if off.nil?
    return "off: a mapping of skill name to the reason it is off" unless off.is_a?(Hash)

    off.each do |name, reason|
      return "off: #{name} needs a reason" unless text?(reason)
      return "off: #{name} is both enabled and off" if enable.include?(name)
    end
    nil
  end

  # YAML 1.1 reads the bare key off as false: it is the key "off" again.
  def normalize(spec)
    spec.is_a?(Hash) ? spec.transform_keys { |k| k == false ? "off" : k } : spec
  end

  def text?(value)
    value.is_a?(String) && !value.strip.empty?
  end

  def escapes?(path)
    path.to_s.start_with?("/") || path.to_s.split("/").include?("..")
  end

  def read_problems(vendors)
    vendors.flat_map do |name, spec|
      spec["use"].reject { |item| File.exist?(File.join(dir(name), item["read"])) }
                 .map { |item| "#{name}: read #{item['read']} is not in the repository" }
    end
  end

  def apply_rows(vendors)
    vendors.flat_map do |name, spec|
      spec["use"].map { |item| [name, item["stage"], item["when"], File.join(@label, "vendors", name, item["read"])] }
    end
  end

  def state(name, spec, sync:)
    path = dir(name)
    return(sync ? clone(name, spec) : "missing") unless File.directory?(File.join(path, ".git"))
    return "modified" unless git(path, "status", "--porcelain").first.empty?
    return "ok" if git(path, "rev-parse", "HEAD").first == spec["ref"]

    sync ? checkout(path, sparse(spec), spec["ref"], done: "updated") : "outdated"
  end

  def clone(name, spec)
    path = dir(name)
    FileUtils.mkdir_p(File.dirname(path))
    FileUtils.rm_rf(path)
    _, ok = git(nil, "clone", "--quiet", "--no-checkout", "--filter=blob:none", "--", spec["url"], path)
    return "failed" unless ok

    checkout(path, sparse(spec), spec["ref"], done: "cloned")
  end

  # Vendors check out their listed paths. Skills check out their folder and the licence file.
  def sparse(spec)
    return Array(spec["paths"]) if spec["paths"]
    return [] unless spec["path"] && spec["path"] != "."

    ["/#{spec['path']}/", "/LICEN*", "/COPYING*"]
  end

  def checkout(path, paths, ref, done:)
    steps = [%w[fetch --quiet origin]]
    steps << (paths.empty? ? %w[sparse-checkout disable] : ["sparse-checkout", "set", "--no-cone", "--", *paths])
    steps << ["checkout", "--quiet", "--detach", ref]
    steps.all? { |step| git(path, *step).last } ? done : "failed"
  end

  def licence_of(path)
    Dir.children(path).find { |name| name.match?(LICENCE) }
  end

  def own_skill_names
    Dir.glob(File.join(skills_dir, "*")).reject do |path|
      File.symlink?(path) || File.basename(path).start_with?(LINK_PREFIX)
    end.flat_map { |path| [File.basename(path), frontmatter_name(path)] }.compact.uniq
  end

  def frontmatter_name(skill_dir)
    lines = File.readlines(File.join(skill_dir, "SKILL.md"), chomp: true, encoding: "utf-8").first(40)
    return nil unless lines.first == "---"

    lines.drop(1).take_while { |line| line != "---" }.each do |line|
      match = line.match(/\Aname:\s*["']?([^"']+?)["']?\s*\z/)
      return match[1] if match
    end
    nil
  rescue Errno::ENOENT, Errno::EISDIR
    nil
  end

  def git(path, *args)
    command = ["git", *(path ? ["-C", path] : []), *args]
    out, _err, status = Open3.capture3({ "GIT_TERMINAL_PROMPT" => "0" }, *command)
    [out.strip, status.success?]
  rescue Errno::ENOENT
    ["", false]
  end

  def hints(states, apply)
    sync = "ruby #{@label}/hooks/vendors.rb sync"
    lines = []
    lines << "Run #{sync} to clone, move to the pinned commit, or link" if (states & TO_SYNC).any?
    lines << "A clone failed (network, url or ref); the kit works without it. Run #{sync} to retry" if states.include?("failed")
    lines << "A vendor has local edits. Vendors are read-only: delete its folder, then run #{sync}" if states.include?("modified")
    lines << "Before work that matches a when, read its read file and apply it" if lines.empty? && !apply.empty?
    table("help", nil, lines.map { |line| [line] }) unless lines.empty?
  end

  def table(name, fields, rows)
    @out.puts "#{name}[#{rows.length}]#{fields && "{#{fields.join(',')}}"}:"
    rows.each { |row| @out.puts "  #{row.map { |cell| quote(cell.to_s) }.join(',')}" }
  end

  def quote(text)
    text.match?(/[,:"\n]|\A\s|\s\z|\A\z/) ? text.inspect : text
  end
end

# The SessionStart hook. Plain output reaches Claude only, so a failure is sent as JSON: `systemMessage` is for
# the person, `additionalContext` keeps the lists for Claude. Never fails the session.
class VendorsSession
  def initialize(root: File.expand_path("..", __dir__), out: $stdout)
    @root = root
    @out = out
  end

  def run
    buffer = StringIO.new
    begin
      wrong = Vendors.new(root: @root, out: buffer).run(["sync"]).zero? ? nil : cause(buffer.string.lines(chomp: true))
    rescue StandardError => e
      wrong = "sync stopped: #{e.message.lines.first.to_s.chomp}"
    end
    @out.puts wrong ? warning(wrong, buffer.string) : buffer.string
    0
  end

  private

  def cause(lines)
    failed = lines.grep(/\A  [^,]+,(?:reference|skills),\h+,failed,/).map { |line| line.strip.split(",").first }
    return "not downloaded or updated: #{failed.join(', ')} (network, access or pinned commit)" unless failed.empty?

    error = lines.grep(/\Aerror: /).first
    return error.delete_prefix("error: ") if error

    start = lines.index { |line| line.start_with?("problems[") }
    return "a vendor has local edits" unless start

    problems = lines.drop(start + 1).take_while { |line| line.start_with?("  ") }
    "#{problems.first.strip.delete_prefix('"').delete_suffix('"')}#{" (and #{problems.size - 1} more)" if problems.size > 1}"
  end

  def warning(wrong, lists)
    message = "Vendors: #{wrong}. The kit works without them. Details: ruby .claude/hooks/vendors.rb sync"
    JSON.generate(
      "systemMessage" => message,
      "hookSpecificOutput" => { "hookEventName" => "SessionStart", "additionalContext" => "#{message}\n#{lists}" }
    )
  end
end

exit(ARGV == ["session"] ? VendorsSession.new.run : Vendors.new.run(ARGV)) if $PROGRAM_NAME == __FILE__
