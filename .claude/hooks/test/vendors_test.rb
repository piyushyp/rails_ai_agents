# frozen_string_literal: true

# Run with: ruby .claude/hooks/test/vendors_test.rb

require "minitest/autorun"
require "stringio"
require "tmpdir"
require "fileutils"
require_relative "../vendors"

class VendorsTest < Minitest::Test
  SHA = "a" * 40
  URL = "https://github.com/a/b.git"

  def setup
    @root = Dir.mktmpdir("vendors")
    FileUtils.mkdir_p(File.join(@root, "skills"))
    @out = StringIO.new
    @vendors = Vendors.new(root: @root, out: @out)
  end

  def teardown
    FileUtils.rm_rf(@root)
  end

  def write_skill(dir, name)
    FileUtils.mkdir_p(dir)
    File.write(File.join(dir, "SKILL.md"), "---\nname: #{name}\ndescription: test\n---\nbody\n")
  end

  def upstream
    File.join(@root, "vendors", "uipro", ".claude", "skills")
  end

  def framework
    File.join(@root, "skills")
  end

  def inject_use(parts = "all")
    [{ "mode" => "inject", "parts" => parts, "when" => "screens are built" }]
  end

  def skill(enable:, use: inject_use, off: nil)
    spec = { "url" => URL, "ref" => SHA, "path" => ".claude/skills", "enable" => enable, "use" => use }
    spec["off"] = off unless off.nil?
    spec
  end

  def links
    Dir.children(framework).select { |n| n.start_with?("vendor--") }.sort
  end

  def start_session(config)
    File.write(File.join(@root, "vendors.yaml"), config)
    assert_equal 0, VendorsSession.new(root: @root, out: @out).run
    @out.string
  end

  def test_session_start_gives_plain_lists_when_all_is_well
    assert_equal "vendors: 0 listed in #{File.basename(@root)}/vendors.yaml\n", start_session("vendors: {}\n")
  end

  def test_session_start_warns_the_person_and_keeps_the_lists_for_claude
    use = [{ "mode" => "tandem", "stage" => "plan", "read" => "README.md", "when" => "x" }]
    spec = { "url" => "file:///nowhere/at/all", "ref" => SHA, "use" => use }
    answer = JSON.parse(start_session(YAML.dump("vendors" => { "axi" => spec })))
    assert_includes answer["systemMessage"], "not downloaded or updated: axi (network"
    assert_equal "SessionStart", answer.dig("hookSpecificOutput", "hookEventName")
    assert_includes answer.dig("hookSpecificOutput", "additionalContext"), "vendors[1]{name,kind,ref,state,licence}:"
  end

  def test_session_start_names_a_mistake_in_the_list
    answer = JSON.parse(start_session(YAML.dump("vendors" => { "axi" => { "url" => URL, "ref" => "main" } })))
    assert_includes answer["systemMessage"], "Vendors: axi: "
    @out.truncate(0)
    @out.rewind
    assert_includes JSON.parse(start_session("vendors: [\n"))["systemMessage"], "is not valid YAML"
  end

  def test_a_vendor_without_use_is_neither_valid_nor_cloned
    valid, _skills, problems = @vendors.validate({ "axi" => { "url" => URL, "ref" => SHA } }, {})
    assert_empty valid
    assert_includes problems.join("\n"), "axi: use: needs at least one item"
  end

  def test_apply_is_replaced_by_use
    _valid, _skills, problems = @vendors.validate({ "axi" => { "url" => URL, "ref" => SHA, "apply" => [] } }, {})
    assert_includes problems.join("\n"), "apply: is replaced by use:"
  end

  def test_a_vendor_is_read_and_never_injected
    use = [{ "mode" => "inject", "stage" => "plan", "read" => "README.md", "when" => "x" }]
    _valid, _skills, problems = @vendors.validate({ "axi" => { "url" => URL, "ref" => SHA, "use" => use } }, {})
    assert_includes problems.join("\n"), "mode must be tandem"
  end

  def test_a_read_path_must_stay_in_the_repository
    use = [{ "mode" => "tandem", "stage" => "plan", "read" => "../secrets", "when" => "x" }]
    _valid, _skills, problems = @vendors.validate({ "axi" => { "url" => URL, "ref" => SHA, "use" => use } }, {})
    assert_includes problems.join("\n"), "read must name a file or folder in the repository"
  end

  def test_a_valid_reference_vendor_passes
    use = [{ "mode" => "tandem", "stage" => "review", "read" => "README.md", "when" => "the diff touches app/" }]
    valid, _skills, problems = @vendors.validate({ "rbp" => { "url" => URL, "ref" => SHA, "use" => use } }, {})
    assert_equal ["rbp"], valid.keys
    assert_empty problems
  end

  def test_skill_parts_must_be_enabled_and_every_enabled_skill_needs_a_use
    use = [{ "mode" => "inject", "parts" => %w[a c], "when" => "x" }]
    _valid, _skills, problems = @vendors.validate({}, { "uipro" => skill(enable: %w[a b], use: use) })
    assert_includes problems.join("\n"), "parts must be all or a list of enabled skills"

    _valid, _skills, problems = @vendors.validate({}, { "uipro" => skill(enable: %w[a b], use: inject_use(%w[a])) })
    assert_includes problems.join("\n"), "enabled but no use item takes it: b"
  end

  def test_off_needs_a_reason_and_never_overlaps_enable
    _valid, _skills, problems = @vendors.validate({}, { "uipro" => skill(enable: %w[a], off: { "b" => "" }) })
    assert_includes problems.join("\n"), "off: b needs a reason"

    _valid, _skills, problems = @vendors.validate({}, { "uipro" => skill(enable: %w[a], off: { "a" => "why" }) })
    assert_includes problems.join("\n"), "off: a is both enabled and off"
  end

  def test_yaml_reads_the_key_off_as_false
    spec = skill(enable: %w[a]).merge(false => { "b" => "reviewed, not needed" })
    _vendors, valid, problems = @vendors.validate({}, { "uipro" => spec })
    assert_equal ["uipro"], valid.keys
    assert_empty problems
  end

  def test_sync_links_enabled_skills_removes_stale_links_and_names_new_upstream_skills
    %w[ui-styling ui-ux-pro-max brand shiny].each { |n| write_skill(File.join(upstream, n), n) }
    write_skill(File.join(framework, "approve-stage"), "approve-stage")
    File.symlink("../nowhere", File.join(framework, "vendor--old"))
    spec = { "uipro" => skill(enable: %w[ui-styling ui-ux-pro-max], off: { "brand" => "not needed" }) }

    rows, problems = @vendors.link_skills(spec, write: true)

    assert_empty problems
    assert_equal %w[vendor--ui-styling vendor--ui-ux-pro-max], links
    assert_equal "../vendors/uipro/.claude/skills/ui-styling", File.readlink(File.join(framework, "vendor--ui-styling"))
    assert_includes @out.string, "NEW upstream skill uipro/shiny"
    refute_includes @out.string, "uipro/brand"
    assert_includes @out.string, "unlinked skills/vendor--old"
    assert_equal [["ui-styling", "uipro", "linked"], ["ui-ux-pro-max", "uipro", "linked"]], rows
  end

  def test_check_names_what_is_not_linked_and_changes_nothing
    write_skill(File.join(upstream, "ui-styling"), "ui-styling")
    rows, problems = @vendors.link_skills({ "uipro" => skill(enable: %w[ui-styling]) }, check: true)
    assert_equal [["ui-styling", "uipro", "not linked"]], rows
    assert_includes problems.join("\n"), "not linked; run sync"
    assert_empty links
  end

  def test_a_framework_skill_name_is_never_replaced
    write_skill(File.join(upstream, "approve-stage"), "approve-stage")
    write_skill(File.join(framework, "approve-stage"), "approve-stage")
    rows, problems = @vendors.link_skills({ "uipro" => skill(enable: %w[approve-stage]) }, write: true)
    assert_equal [["approve-stage", "uipro", "blocked"]], rows
    assert_includes problems.join("\n"), "is a framework skill's name"
    assert_empty links
    assert File.directory?(File.join(framework, "approve-stage"))
  end

  # The security-audit skill names its vendor files itself, outside the stage map: each one must be checked out.
  def test_the_files_the_security_audit_skill_names_are_checked_out
    kit = File.expand_path("../..", __dir__)
    spec = YAML.safe_load_file(File.join(kit, "vendors.yaml"))["vendors"]["cloudflare_security_audit"]
    section = File.read(File.join(kit, "skills/security-audit/SKILL.md"))[/^## Vendor Method\n.*?(?=^## )/m]
    named = section.scan(/^\| `([^`]+\.md)`/).flatten
    refute_empty named
    checked_out = spec["paths"].map { |path| path.delete_prefix("/skills/security-audit/") }
    assert_equal [], named - checked_out
    assert_equal [], spec["paths"].reject { |path| path.end_with?(".md", "/LICENSE") }, "documents only, no scripts"
  end
end
