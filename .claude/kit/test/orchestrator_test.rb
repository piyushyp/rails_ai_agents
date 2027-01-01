# frozen_string_literal: true

# Run with: ruby .claude/kit/test/orchestrator_test.rb

require "minitest/autorun"
require "json"
require "stringio"
require "tmpdir"
require_relative "../lib/cli"

class OrchestratorTest < Minitest::Test
  PASSING = { "examples" => [{ "status" => "passed" }],
              "summary" => { "duration" => 0.5, "example_count" => 1, "failure_count" => 0, "pending_count" => 0 } }.freeze
  FAILING = { "examples" => [{ "status" => "failed", "full_description" => "Order archives", "file_path" => "./spec/models/order_spec.rb",
                               "line_number" => 5, "exception" => { "class" => "NameError", "message" => "uninitialized constant Order" } }],
              "summary" => { "duration" => 0.5, "example_count" => 1, "failure_count" => 1, "pending_count" => 0 } }.freeze
  CLEAN = { "files" => [{ "path" => "app/models/order.rb", "offenses" => [] }], "summary" => { "inspected_file_count" => 1 } }.freeze
  DIRTY = { "files" => [{ "path" => "app/models/order.rb",
                          "offenses" => [{ "cop_name" => "Style/StringLiterals", "message" => "Prefer double-quoted strings.", "location" => { "line" => 3 } }] }],
            "summary" => { "inspected_file_count" => 1 } }.freeze
  TASKS = <<~TEXT
    # Tasks: Archive order

    ## Phase 1: Setup

    - [X] T001 Add archive route in `config/routes.rb`

    ## Phase 2: Foundational

    - [ ] T002 Add archived_at to orders in db/migrate/20260101000000_add_archived_at_to_orders.rb
    - [ ] T003 [P] [US1] Write Order model spec in `spec/models/order_spec.rb`
    - [ ] T004 [US1] Add archive scope to app/models/order.rb
    - [ ] T005 [US1] Add a Turbo Stream response for the archive action in app/views/orders/archive.turbo_stream.erb
    - [ ] T006 Write the release note
  TEXT

  def setup
    @dir = Dir.mktmpdir
    @commands = []
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def write(path, text)
    full = File.join(@dir, path)
    FileUtils.mkdir_p(File.dirname(full))
    File.write(full, text)
    path
  end

  def story(id, needs: "None", use_cases: "UC-01", status: "Ready", api: "None", data: "None")
    write("requirements/user-stories/#{id}-some-title.md", <<~TEXT)
      # #{id}: Title of #{id}

      | Field | Value |
      |---|---|
      | Story ID | #{id} |
      | Story Points | 3 |
      | Status | #{status} |
      | Dependencies | #{needs} |
      | Use Cases | #{use_cases} |
      | API Operations | #{api} |
      | Data Entities | #{data} |
    TEXT
  end

  def plan(*ids)
    write("requirements/use-cases/UC-01-archive.md", "# UC-01: Archive\n\n## UC-02: Restore\n") unless File.exist?(File.join(@dir, "requirements/use-cases"))
    write("sprint.md", "# Sprint 12\n\n#{ids.each_with_index.map { |id, index| "#{index + 1}. #{id}" }.join("\n")}\n")
  end

  # Runs the CLI with a fake command runner: `rspec` is the report RSpec would write, `rubocop` the JSON it would print.
  def kit(*argv, rspec: PASSING, rubocop: CLEAN, practices: [])
    out = StringIO.new
    runner = lambda do |*command|
      @commands << command
      File.write(command[command.index("--output-file") + 1], JSON.generate(practices)) if command.include?("--output-file") && practices
      File.write(command[command.index("--out") + 1], JSON.generate(rspec)) if command.include?("--out") && rspec
      [command.include?("rubocop") ? JSON.generate(rubocop) : "", "", true]
    end
    code = Kit::CLI.new(out: out, runner: runner, root: @dir).run(argv)
    [out.string, code]
  end

  def run_json
    JSON.parse(File.read(File.join(@dir, ".specify/orchestrator/run.json")))
  end

  def started_run
    story("US-001")
    story("US-002", needs: "US-001")
    story("US-003", needs: "None")
    kit("run", "start", plan("US-001", "US-002", "US-003"))
    write("specs/001/tasks.md", TASKS)
    kit("run", "tasks", "US-001", "specs/001/tasks.md")
  end

  # --- stories ---

  def test_stories_prints_the_plan_in_the_given_order
    story("US-001")
    story("US-003", needs: "US-001", use_cases: "UC-01, UC-02")
    out, code = kit("stories", plan("US-001", "US-003"))
    assert_equal 0, code
    assert_includes out, "sprint: Sprint 12"
    assert_includes out, "plan: sound, 2 stories in build order"
    assert_includes out, "stories[2]{order,id,title,status,points,needs,use_cases}:"
    assert_includes out, "  2,US-003,Title of US-003,Ready,3,US-001,UC-01 UC-02"
  end

  def test_stories_never_reorders_and_reports_a_story_placed_before_one_it_needs
    story("US-001")
    story("US-003", needs: "US-001")
    out, code = kit("stories", plan("US-003", "US-001"))
    assert_equal 1, code
    assert_includes out, "plan: 1 problem;"
    assert_includes out, "  1,US-003"
    assert_includes out, "  US-003,\"is placed before US-001, which it needs\""
  end

  def test_stories_reports_missing_story_use_case_and_duplicate
    story("US-001", use_cases: "UC-09")
    out, code = kit("stories", plan("US-001", "US-002", "US-001"))
    assert_equal 1, code
    assert_includes out, "US-001,is listed 2 times in the sprint plan"
    assert_includes out, "US-002,has no story file under requirements/user-stories"
    assert_includes out, "realises UC-09, which has no use case under requirements/use-cases"
  end

  def test_stories_reports_a_circle_once
    story("US-001", needs: "US-002")
    story("US-002", needs: "US-001")
    out, code = kit("stories", plan("US-001", "US-002"))
    assert_equal 1, code
    assert_equal 1, out.scan("circle of stories").length
    assert_includes out, "US-001 -> US-002 -> US-001"
  end

  def test_stories_needed_story_outside_the_sprint_must_be_done
    story("US-001", status: "Draft")
    story("US-002", needs: "US-001")
    out, code = kit("stories", plan("US-002"))
    assert_equal 1, code
    assert_includes out, "needs US-001, which is not in this sprint and not Done"

    story("US-001", status: "Done")
    assert_equal 0, kit("stories", plan("US-002")).last
  end

  def test_stories_takes_ids_without_a_plan_file_and_does_not_match_longer_ids
    story("US-001")
    story("US-0011")
    plan
    out, code = kit("stories", "US-001")
    assert_equal 0, code
    assert_includes out, "sprint: Stories US-001"
    assert_includes out, "plan: sound, 1 story in build order"
  end

  def gated_plan(status, *ids)
    path = plan(*ids)
    File.write(File.join(@dir, path), "\n## Approval Gate\n- Status: #{status}\n- Date: 2027-05-03\n\n## Feedback\n- FB-1 — Status: open\n", mode: "a")
    path
  end

  def manifest(id, state)
    write("requirements/user-stories/#{id}-some-title.manifest.yaml", "story: #{id}\nstate: #{state}\n")
  end

  def test_stories_refuses_a_plan_whose_gate_is_not_approved
    story("US-001")
    manifest("US-001", "pinned")
    out, code = kit("stories", gated_plan("IN_REVIEW", "US-001"))
    assert_equal 1, code
    assert_includes out, "the sprint plan is not approved: its Approval Gate is IN_REVIEW"
    assert_equal 1, kit("run", "start", "sprint.md").last
    refute File.exist?(File.join(@dir, ".specify/orchestrator/run.json"))

    assert_equal 0, kit("stories", gated_plan("APPROVED", "US-001")).last
  end

  def test_stories_with_a_gate_needs_a_pinned_manifest_for_every_story_not_done
    story("US-001", status: "Done")
    story("US-002")
    story("US-003")
    manifest("US-002", "stale")
    out, code = kit("stories", gated_plan("APPROVED", "US-001", "US-002", "US-003"))
    assert_equal 1, code
    assert_includes out, "US-002,\"is not pinned: its manifest says stale\""
    assert_includes out, "US-003,\"is not pinned: it has no manifest beside it\""
    refute_includes out, "US-001,\"is not pinned"
  end

  def test_stories_without_a_gate_checks_only_the_manifests_that_exist
    story("US-001")
    story("US-002")
    assert_equal 0, kit("stories", plan("US-001", "US-002")).last

    manifest("US-001", "draft")
    out, code = kit("stories", "US-001")
    assert_equal 1, code
    assert_includes out, "its manifest says draft"
  end

  def test_stories_usage_and_missing_plan
    assert_equal 2, kit("stories").last
    assert_equal 2, kit("stories", "--fast").last
    out, code = kit("stories", "nowhere.md")
    assert_equal 1, code
    assert_includes out, "error: sprint plan not found: nowhere.md"
    out, code = kit("stories", write("empty.md", "# Sprint 13\n"))
    assert_equal 1, code
    assert_includes out, "the sprint plan lists no stories"
  end

  # --- check ---

  def test_check_passes_when_specs_rubocop_and_practices_pass
    write("Gemfile.lock", "GEM\n  specs:\n    rails_best_practices (1.25.3)\n")
    out, code = kit("check", "spec/models/order_spec.rb:5", "app/models/order.rb")
    assert_equal 0, code
    assert_equal "rspec: 1 example, 0 failed, 0 pending (0.5s)\nrubocop: 1 file, 0 offenses\n" \
                 "rails_best_practices: 0 warnings in app/models/order.rb (0 in the whole application)\ncheck: pass\n", out
    assert_equal %w[bundle exec rspec spec/models/order_spec.rb:5], @commands[0].first(4)
    assert_equal %w[bundle exec rubocop --format json spec/models/order_spec.rb app/models/order.rb], @commands[1]
  end

  def test_check_fails_on_offenses_and_lists_them
    out, code = kit("check", rubocop: DIRTY)
    assert_equal 1, code
    assert_includes out, "rubocop: 1 file, 1 offense\n"
    assert_includes out, "offenses[1]{location,cop,message}:"
    assert_includes out, "  \"app/models/order.rb:3\",Style/StringLiterals,Prefer double-quoted strings."
    assert_includes out, "check: fail"
  end

  def test_check_fails_on_failing_specs_or_a_missing_rubocop_report
    assert_equal 1, kit("check", rspec: FAILING).last
    out, code = kit("check", rubocop: "not a report")
    assert_equal 1, code
    assert_includes out, "error: rubocop did not produce a report"
  end

  def test_check_skips_rubocop_for_paths_without_ruby
    out, code = kit("check", "app/views/orders/show.html.erb")
    assert_equal 0, code
    assert_includes out, "rubocop: skipped, no Ruby file in the paths"
    assert_equal 1, @commands.length
  end

  # --- practices ---

  def warning(path, line, message)
    { "filename" => File.join(@dir, path), "line_number" => line.to_s, "message" => message }
  end

  def test_practices_uses_the_config_of_the_application_and_otherwise_the_kit_default
    assert_equal 0, kit("practices").last
    config = @commands.last[@commands.last.index("--config") + 1]
    assert_equal Kit::Practices::DEFAULT_CONFIG, config
    assert_path_exists config

    write("config/rails_best_practices.yml", "")
    kit("practices")
    assert_equal "config/rails_best_practices.yml", @commands.last[@commands.last.index("--config") + 1]
  end

  def test_practices_lists_warnings_with_paths_from_the_application_root
    write("config/rails_best_practices.yml", "")
    found = [warning("app/models/order.rb", 3, "default_scope is evil"), warning("app/controllers/orders_controller.rb", 9, "Don't rescue Exception")]
    out, code = kit("practices", practices: found)
    assert_equal 1, code
    assert_includes out, "rails_best_practices: 2 warnings\n"
    assert_includes out, "warnings[2]{location,practice}:"
    assert_includes out, "  \"app/models/order.rb:3\",default_scope is evil"
    command = @commands.first
    assert_equal %w[bundle exec rails_best_practices . --silent --without-color --config config/rails_best_practices.yml --format json], command.first(10)
    refute_includes command, "--load-plugins"
  end

  def test_practices_shows_only_the_paths_asked_for_and_passes_when_they_are_clean
    write("config/rails_best_practices.yml", "")
    found = [warning("app/models/order.rb", 3, "default_scope is evil"), warning("app/models/order_item.rb", 4, "law of demeter")]
    out, code = kit("practices", "app/models/order.rb:3", practices: found)
    assert_equal 1, code
    assert_includes out, "rails_best_practices: 1 warning in app/models/order.rb (2 in the whole application)"
    refute_includes out, "order_item"
    out, code = kit("practices", "app/controllers/", practices: found)
    assert_equal 0, code
    assert_equal "rails_best_practices: 0 warnings in app/controllers (2 in the whole application)\n", out
    assert_equal "rails_best_practices: 0 warnings\n", kit("practices").first
  end

  def test_practices_truncates_and_reports_a_tool_that_did_not_run
    write("config/rails_best_practices.yml", "")
    found = (1..5).map { |line| warning("app/models/order.rb", line, "law of demeter") }
    out, = kit("practices", "--limit", "2", practices: found)
    assert_includes out, "count: 2 of 5 total"
    assert_includes out, "warnings[2]{location,practice}:"
    out, code = kit("practices", practices: nil)
    assert_equal 1, code
    assert_includes out, "error: rails_best_practices did not produce a report"
    assert_includes out, "gem \"rails_best_practices\""
    assert_equal 2, kit("practices", "--limit", "none").last
    assert_equal 2, kit("practices", "--loud").last
  end

  def test_check_without_the_gem_says_practices_are_skipped_unless_the_application_has_a_config
    out, code = kit("check", "app/models/order.rb")
    assert_equal 0, code
    assert_includes out, "rails_best_practices: skipped, the gem is not in the Gemfile; add `gem \"rails_best_practices\""
    assert(@commands.none? { |command| command.include?("rails_best_practices") })

    write("config/rails_best_practices.yml", "")
    assert_equal 1, kit("check", "app/models/order.rb", practices: nil).last
  end

  def test_check_includes_practices_when_the_gem_is_installed
    write("Gemfile.lock", "GEM\n  specs:\n    rails_best_practices (1.25.3)\n")
    found = [warning("app/models/order.rb", 3, "default_scope is evil")]
    out, code = kit("check", "spec/models/order_spec.rb", "app/models/order.rb", practices: found)
    assert_equal 1, code
    assert_includes out, "rails_best_practices: 1 warning in app/models/order.rb"
    assert_includes out, "check: fail"
    out, code = kit("check", "spec/models/order_spec.rb", "app/models/order_item.rb", practices: found)
    assert_equal 0, code
    assert_includes out, "rails_best_practices: 0 warnings in app/models/order_item.rb (1 in the whole application)\ncheck: pass"
    assert_equal 1, kit("check", practices: found).last
  end

  def test_check_with_only_spec_paths_does_not_run_practices
    write("config/rails_best_practices.yml", "")
    out, code = kit("check", "spec/models/order_spec.rb")
    assert_equal 0, code
    refute_includes out, "rails_best_practices"
  end

  # --- run: start, status ---

  def test_run_start_writes_the_state_and_names_the_next_step
    story("US-001", status: "Done")
    story("US-002", needs: "US-001")
    out, code = kit("run", "start", plan("US-001", "US-002"))
    assert_equal 0, code
    assert_includes out, "stories: 1 done, 1 waiting (2 total)"
    assert_includes out, "next: US-002 has no tasks yet"
    assert_equal %w[done waiting], run_json["stories"].map { |item| item["status"] }
    assert_equal ["UC-01"], run_json["stories"][1]["use_cases"]
  end

  def test_run_start_refuses_an_unsound_plan_and_a_second_run
    story("US-001", needs: "US-002")
    story("US-002")
    out, code = kit("run", "start", plan("US-001", "US-002"))
    assert_equal 1, code
    assert_includes out, "is placed before US-002"
    refute File.exist?(File.join(@dir, ".specify/orchestrator/run.json"))

    kit("run", "start", plan("US-002"))
    out, code = kit("run", "start", plan("US-002"))
    assert_equal 1, code
    assert_includes out, "error: a run already exists"
    out, code = kit("run", "start", plan("US-002"), "--new")
    assert_equal 0, code
    assert_match(/^archived: \.specify\/orchestrator\/run-\d+\.json$/, out)
  end

  def test_run_without_a_state_file_says_how_to_start
    out, code = kit("run", "status")
    assert_equal 1, code
    assert_includes out, "error: no run in .specify/orchestrator/run.json"
    assert_equal 2, kit("run", "jump").last
    assert_equal 2, kit("run", "status", "--loud").last
  end

  # --- run: tasks and routing ---

  def test_run_tasks_reads_tasks_and_routes_each_by_the_routing_table
    started_run
    tasks = run_json["stories"][0]["tasks"]
    assert_equal %w[T001 T002 T003 T004 T005 T006], tasks.map { |task| task["id"] }
    assert_equal %w[main migration-agent rspec-agent model-agent turbo-agent general-purpose], tasks.map { |task| task["agent"] }
    assert_equal "done", tasks[0]["status"]
    assert_equal "Phase 2: Foundational", tasks[2]["phase"]
    assert tasks[2]["parallel"]
    assert_equal ["spec/models/order_spec.rb"], tasks[2]["files"]
    assert_equal "Write Order model spec in spec/models/order_spec.rb", tasks[2]["description"]
  end

  def test_run_tasks_keeps_the_state_of_known_tasks
    started_run
    kit("run", "red", "US-001", "T003", "spec/models/order_spec.rb", rspec: FAILING)
    kit("run", "tasks", "US-001", "specs/001/tasks.md")
    assert_equal "red", run_json["stories"][0]["tasks"][2]["status"]
  end

  # --- run: gates ---

  def test_red_gate_needs_a_failing_spec
    started_run
    out, code = kit("run", "red", "US-001", "T003", "spec/models/order_spec.rb", rspec: PASSING)
    assert_equal 1, code
    assert_includes out, "gate: refused; the spec passes before the code is written"
    assert_equal "pending", run_json["stories"][0]["tasks"][2]["status"]

    assert_equal 1, kit("run", "red", "US-001", "T003", "spec/models/order_spec.rb", rspec: nil).last
    out, code = kit("run", "red", "US-001", "T003", "spec/models/order_spec.rb", rspec: FAILING)
    assert_equal 0, code
    assert_includes out, "gate: pass; T003 is red"
    assert_includes out, "next: US-001 T002 (migration-agent, pending)"
    assert_equal "red", run_json["stories"][0]["tasks"][2]["status"]
    assert_equal "building", run_json["stories"][0]["status"]
    assert_equal 2, kit("run", "red", "US-001", "T003").last
  end

  def test_green_and_done_gates_need_passing_checks
    started_run
    out, code = kit("run", "green", "US-001", "T004", "spec/models/order_spec.rb", rspec: FAILING)
    assert_equal 1, code
    assert_includes out, "gate: refused; the specs do not pass; T004 stays pending"
    assert_equal 0, kit("run", "green", "US-001", "T004", "spec/models/order_spec.rb").last
    out, code = kit("run", "done", "US-001", "T004", "spec/models/order_spec.rb", "app/models/order.rb", rubocop: DIRTY)
    assert_equal 1, code
    assert_includes out, "gate: refused; the check does not pass; T004 stays green"
    out, code = kit("run", "done", "US-001", "T004", "spec/models/order_spec.rb", "app/models/order.rb")
    assert_equal 0, code
    assert_includes out, "gate: pass; T004 is done"
    assert_includes out, "next: US-001 T002 (migration-agent, pending)"
    assert_includes kit("run", "done", "US-001", "T004").first, "error: T004 is done; a finished task is not moved again"
  end

  def test_second_failed_attempt_fails_the_story_and_blocks_those_that_need_it
    started_run
    out, code = kit("run", "fail", "US-001", "T004", "--note", "scope returns nil")
    assert_equal 0, code
    assert_includes out, "T004 attempt 1 of 2 failed"
    out, = kit("run", "fail", "US-001", "T004")
    assert_includes out, "task: T004 failed after 2 attempts"
    assert_includes out, "story: US-001 is failed"
    assert_includes out, "blocked: US-002"
    assert_includes out, "next: US-003 has no tasks yet"
    assert_equal %w[failed blocked waiting], run_json["stories"].map { |item| item["status"] }
  end

  # --- run: story ---

  def test_story_is_done_only_when_every_task_is_done
    started_run
    out, code = kit("run", "story", "US-001", "done")
    assert_equal 1, code
    assert_includes out, "error: US-001 still has 5 tasks not done: T002 T003 T004 T005 T006"
    assert_includes kit("run", "story", "US-002", "done").first, "US-002 has no tasks recorded"
    %w[T002 T003 T004 T005 T006].each { |task| kit("run", "done", "US-001", task) }
    out, code = kit("run", "story", "US-001", "done", "--note", "reviewed", "--feature", "specs/001")
    assert_equal 0, code
    assert_includes out, "next: US-002 has no tasks yet"
    assert_equal "specs/001", run_json["stories"][0]["feature"]
  end

  def test_set_aside_story_holds_back_only_the_stories_that_need_it
    started_run
    out, = kit("run", "story", "US-001", "set_aside", "--note", "2 open questions")
    assert_includes out, "next: US-003 has no tasks yet"
    out, = kit("run", "status")
    assert_includes out, "  2,US-002,waiting,0/0,US-001,waits for a story that is set aside"
    assert_equal 2, kit("run", "story", "US-001", "finished").last
    assert_equal 1, kit("run", "story", "US-009", "done").last
  end

  # --- API contracts: OpenAPI 3.1 in requirements/api ---

  API_CONTRACT = <<~YAML
    openapi: 3.1.0
    security:
      - bearerAuth: []
    info:
      title: Orders
      version: 1.0.0
    paths:
      /orders/{id}/archive:
        post:
          operationId: archiveOrder
          x-owner: order.customer_id
          summary: Archive a paid order
          parameters:
            - name: id
              in: path
              required: true
              schema:
                type: integer
          responses:
            "200":
              $ref: "#/components/responses/Order"
    components:
      responses:
        Order:
          description: The archived order
          content:
            application/json:
              schema:
                $ref: "#/components/schemas/Order"
      schemas:
        Order:
          type: object
          required: [id, archived_at]
          properties:
            id: { type: integer }
            archived_at: { type: string, format: date-time }
  YAML

  def sprint_with_contract(api:)
    write("requirements/api/orders.yaml", API_CONTRACT)
    story("US-001", api: api)
    plan("US-001")
  end

  def test_stories_passes_when_every_story_operation_is_in_a_contract_and_used
    sprint_with_contract(api: "archiveOrder")
    out, code = kit("stories", "sprint.md")
    assert_equal 0, code, out
  end

  def test_stories_names_an_operation_no_contract_defines
    sprint_with_contract(api: "cancelOrder")
    out, code = kit("stories", "sprint.md")
    assert_equal 1, code
    assert_includes out, "uses API operation cancelOrder, which is not in requirements/api"
  end

  def test_stories_says_when_the_api_of_a_story_is_not_designed_yet
    ["Pending", "pending", "Pending, designed later"].each do |value|
      story("US-001", api: value)
      out, code = kit("stories", plan("US-001"))
      assert_equal 1, code
      assert_includes out, "plan: 1 problem;"
      assert_includes out, "has API Operations Pending: its API is not designed yet"
    end
  end

  def test_the_filled_in_story_example_is_read_in_full
    templates = File.expand_path("../../../.specify/templates", __dir__)
    text = File.read(File.join(templates, "user-story-example.md"))
    write("requirements/user-stories/US-005-lend-a-toy.md", text)
    story = Kit::Sprint.new(["US-005"], root: @dir).stories.first
    assert_equal "Lend a Toy to a Family", story.title
    assert_equal "Draft", story.status
    assert_equal "2", story.points
    assert_equal %w[US-003 US-004], story.needs
    assert_equal %w[UC-002], story.use_cases
    assert_equal %w[loans_create toys_index], story.operations
    assert_equal %w[loans toys families], story.entities

    outline = ->(body) { body.scan(/^## .+$|^### (?:In|Out) .+$|^\| (?!Field)[A-Z][\w ]+(?= \|)/) }
    assert_equal outline.call(File.read(File.join(templates, "user-story-template.md"))), outline.call(text)
  end

  def test_stories_names_a_contract_operation_no_story_uses
    sprint_with_contract(api: "None")
    out, code = kit("stories", "sprint.md")
    assert_equal 1, code
    assert_includes out, "is in requirements/api/orders.yaml but no story uses it"
  end

  def test_stories_names_what_is_wrong_in_a_contract
    write("requirements/api/orders.yaml", API_CONTRACT.sub("openapi: 3.1.0", "openapi: 3.0.3").sub(/^\s+operationId: archiveOrder\n/, ""))
    story("US-001")
    plan("US-001")
    out, code = kit("stories", "sprint.md")
    assert_equal 1, code
    assert_includes out, "openapi must be 3.1.x or 3.2.x, or swagger 2.0, found 3.0.3"
    assert_includes out, "POST /orders/{id}/archive has no operationId"
  end

  def test_the_contract_command_shows_one_operation_with_its_refs_resolved
    write("requirements/api/orders.yaml", API_CONTRACT)
    out, code = kit("contract", "archiveOrder")
    assert_equal 0, code
    assert_includes out, "method: POST"
    assert_includes out, "path: /orders/{id}/archive"
    assert_includes out, "archived_at:"
    refute_includes out, "$ref"
  end

  def test_the_contract_command_lists_operations_and_refuses_an_unknown_one
    write("requirements/api/orders.yaml", API_CONTRACT)
    out, code = kit("contract")
    assert_equal 0, code
    assert_includes out, "operations[1]"
    out, code = kit("contract", "nope")
    assert_equal 1, code
    assert_includes out, "error: no operation nope in requirements/api"
  end

  def test_the_sprint_plan_can_point_at_another_api_folder
    write("contracts/api/orders.yaml", API_CONTRACT)
    write("requirements/use-cases/UC-01-archive.md", "# UC-01: Archive\n")
    story("US-001", api: "archiveOrder")
    write("sprint.md", "# Sprint 12\n\nAPI: contracts/api\n\n1. US-001\n")
    out, code = kit("stories", "sprint.md")
    assert_equal 0, code, out
  end

  # --- data model: SQL and document schemas in requirements/data-model ---

  ORDERS_SQL = <<~SQL
    CREATE TABLE IF NOT EXISTS orders (
      id bigserial PRIMARY KEY,
      archived_at timestamptz
    );
  SQL

  def sprint_with_data(data:)
    write("requirements/data-model/orders.sql", ORDERS_SQL)
    story("US-001", data: data)
    plan("US-001")
  end

  def test_stories_pass_when_their_data_entities_exist_in_sql_or_a_document_schema
    sprint_with_data(data: "orders")
    write("requirements/data-model/audit_events.schema.json", JSON.generate("title" => "audit_events", "type" => "object"))
    out, code = kit("stories", "sprint.md")
    assert_equal 0, code, out
  end

  def test_stories_name_a_data_entity_the_model_does_not_define
    sprint_with_data(data: "ghosts")
    out, code = kit("stories", "sprint.md")
    assert_equal 1, code
    assert_includes out, "uses data entity ghosts, which is not in requirements/data-model"
  end

  def test_the_data_model_names_a_document_without_a_title_and_a_duplicate_table
    write("requirements/data-model/a.schema.json", JSON.generate("type" => "object"))
    write("requirements/data-model/orders.sql", ORDERS_SQL)
    write("requirements/data-model/again.sql", ORDERS_SQL)
    out, code = kit("model")
    assert_equal 1, code
    assert_includes out, "has no title: the title names the collection"
    assert_includes out, "orders is defined twice"
  end

  def test_the_model_command_shows_one_entity_and_lists_them
    write("requirements/data-model/orders.sql", ORDERS_SQL)
    write("requirements/data-model/audit_events.schema.json", JSON.generate("title" => "audit_events", "type" => "object"))
    out, code = kit("model")
    assert_equal 0, code
    assert_includes out, "entities[2]"
    out, code = kit("model", "orders")
    assert_equal 0, code
    assert_includes out, "kind: table"
    assert_includes out, "archived_at timestamptz"
    assert_equal 1, kit("model", "ghosts").last
  end

  # --- design forms: tech specs, PlantUML entity diagrams, Swagger 2.0 ---

  def test_a_markdown_tech_spec_with_an_openapi_block_is_a_contract
    write("requirements/api/orders.md", "# Orders tech spec\n\nThe archive endpoint.\n\n```yaml\n" + API_CONTRACT + "```\n")
    story("US-001", api: "archiveOrder")
    plan("US-001")
    out, code = kit("stories", "sprint.md")
    assert_equal 0, code, out
  end

  def test_a_swagger_2_file_is_read_as_a_contract
    write("requirements/api/old.yaml", "swagger: \"2.0\"\nsecurity: []\ninfo:\n  title: Old\n  version: 1\npaths:\n  /x:\n    get:\n      operationId: oldThing\n      responses:\n        200:\n          description: ok\n")
    out, code = kit("contract")
    assert_equal 0, code
    assert_includes out, "oldThing"
  end

  def test_a_plantuml_entity_diagram_defines_data_entities
    write("requirements/data-model/orders.puml", "@startuml\nentity \"Orders\" as orders {\n  * id : bigint\n  archived_at : timestamptz\n}\n@enduml\n")
    story("US-001", data: "orders")
    plan("US-001")
    out, code = kit("stories", "sprint.md")
    assert_equal 0, code, out
    out, = kit("model", "orders")
    assert_includes out, "kind: entity"
  end

  def test_a_markdown_design_with_a_sql_block_defines_tables
    write("requirements/data-model/design.md", "# Design\n\n```sql\nCREATE TABLE IF NOT EXISTS invoices (\n  id bigserial PRIMARY KEY\n);\n```\n")
    story("US-001", data: "invoices")
    plan("US-001")
    out, code = kit("stories", "sprint.md")
    assert_equal 0, code, out
  end

  # --- requirements output: OpenAPI 3.2, cross-file refs, data dictionary tables ---

  SHARED_SPEC = <<~YAML
    openapi: 3.2.0
    info:
      title: Shared
      version: 1.0.0
    components:
      schemas:
        Order:
          type: object
          required: [id, archived_at]
          properties:
            id: { type: integer }
            archived_at: { type: string, format: date-time }
  YAML

  SPLIT_CONTRACT = <<~YAML
    openapi: 3.2.0
    security:
      - bearerAuth: []
    info:
      title: Orders
      version: 1.0.0
    paths:
      /orders/{id}/archive:
        post:
          operationId: archiveOrder
          x-owner: order.customer_id
          responses:
            "200":
              description: The archived order
              content:
                application/json:
                  schema:
                    $ref: "_shared.openapi.yaml#/components/schemas/Order"
  YAML

  def test_openapi_3_2_is_accepted
    write("requirements/api/orders.yaml", API_CONTRACT.sub("openapi: 3.1.0", "openapi: 3.2.0"))
    story("US-001", api: "archiveOrder")
    plan("US-001")
    out, code = kit("stories", "sprint.md")
    assert_equal 0, code, out
  end

  def test_a_ref_into_a_shared_file_of_the_folder_is_resolved
    write("requirements/api/_shared.openapi.yaml", SHARED_SPEC)
    write("requirements/api/orders.yaml", SPLIT_CONTRACT)
    out, code = kit("contract", "archiveOrder")
    assert_equal 0, code, out
    assert_includes out, "archived_at:"
    refute_includes out, "$ref"
  end

  def test_a_data_dictionary_table_defines_its_entities_and_not_the_relationship_table
    write("requirements/data-model/data-dictionary.md", "# Data dictionary\n\n| Entity | Attribute | Type |\n| --- | --- | --- |\n| Order | id | bigint |\n| Order | archived_at | timestamp |\n| Customer | name | string |\n\n| Entity A | Relationship | Entity B |\n| --- | --- | --- |\n| Order | belongs to | Customer |\n")
    story("US-001", data: "Order")
    plan("US-001")
    out, code = kit("stories", "sprint.md")
    assert_equal 0, code, out
    out, = kit("model")
    assert_includes out, "entities[2]"
    out, = kit("model", "Customer")
    assert_includes out, "kind: entity"
  end

  # --- the requirements as the requirements kit writes them, read where they are ---

  LOAN_DIAGRAM = "@startuml\nentity Loan {\n  return_on : date\n}\nentity LoanDecision #F2F3F4 {\n  result : enum\n}\nentity \"User\\n(access)\" as User #F2F3F4\nLoan ||--o| LoanDecision\n@enduml\n"
  LOAN_DICTIONARY = "# Lending\n\n| Entity | Attribute | Type |\n|---|---|---|\n| Loan | return_on | date |\n| LoanDecision | result | enum |\n"

  def numbered_requirements(api: "archiveOrder", data: "loans, loan_decisions")
    story("US-001", api: api, data: data)
    FileUtils.mkdir_p(File.join(@dir, "requirements/04-stories/UC-01/v0.1.0"))
    FileUtils.mv(File.join(@dir, "requirements/user-stories/US-001-some-title.md"), File.join(@dir, "requirements/04-stories/UC-01/v0.1.0"))
    FileUtils.rm_rf(File.join(@dir, "requirements/user-stories"))
    write("requirements/04-stories/UC-01/v0.1.0/US-001-some-title.manifest.yaml", "story: US-001\nstate: pinned\n")
    write("requirements/03-usecases/UC-01-lend.md", "# UC-01: Lend\n")
    write("requirements/11-api-design/orders.openapi.yaml", API_CONTRACT)
    write("requirements/07-data-model/er-diagrams/lending.puml", LOAN_DIAGRAM)
    write("requirements/07-data-model/er-diagrams/lending.md", LOAN_DICTIONARY)
    write("requirements/04-stories/sprints/Sprint-1.md", <<~TEXT)
      # Sprint 1

      **Work in this sprint**

      | kind | id | name | source UC | discipline | PRE |
      |---|---|---|---|---|---|
      | story | US-001 | Lend a toy | UC-01 | Full Stack | US-000 |

      **Entry criteria**

      - US-000 of Sprint 0 is done

      ## Approval Gate
      - Status: APPROVED
    TEXT
  end

  def test_a_sprint_of_the_requirements_kit_is_read_where_it_stands
    out, code = kit("stories", numbered_requirements)
    assert_equal 0, code, out
    assert_includes out, "plan: sound, 1 story in build order"
  end

  def test_an_entity_in_a_diagram_and_a_dictionary_is_one_and_found_by_its_table_name
    numbered_requirements
    out, code = kit("model", "loan_decisions")
    assert_equal 0, code, out
    assert_includes out, "entity: LoanDecision"
    assert_includes out, "result : enum"
    assert_includes out, "| LoanDecision | result | enum |"
    write("requirements/07-data-model/er-diagrams/again.puml", LOAN_DIAGRAM)
    assert_includes kit("model").first, "Loan is defined twice"
  end

  def test_a_diagram_alias_and_a_table_named_in_the_dictionary_lead_to_one_entity
    write("requirements/07-data-model/staff.puml", "@startuml\nentity \"StaffMember\" as staff_member {\n  *name : string\n}\n@enduml\n")
    write("requirements/07-data-model/staff.md", "| Entity | Attribute |\n|---|---|\n| StaffMember (staff) | name |\n| StaffMember | grade |\n")
    assert_includes kit("model").first, "entities[1]"
    %w[StaffMember staff_member staff].each do |name|
      out, code = kit("model", name)
      assert_equal 0, code, name
      assert_includes out, "entity: StaffMember"
      assert_includes out, "| StaffMember | grade |"
    end
  end

  def test_table_names_follow_the_rails_rule
    names = { "Loan" => "loans", "LoanDecision" => "loan_decisions", "Family" => "families", "Day" => "days",
              "Address" => "addresses", "Person" => "people", "Child" => "children" }
    names.each { |entity, table| assert_equal table, Kit::DataModel.table_name(entity) }
  end

  def test_an_operation_of_a_later_sprint_is_known_from_the_story_index
    plan = numbered_requirements(api: "None")
    assert_includes kit("stories", plan).first, "but no story uses it"
    write("requirements/04-stories/backlog-index.md", "| US id | covers |\n|---|---|\n| US-009 | uses: Loan · delivers: listOrders, archiveOrder · needs: P-1 |\n")
    out, code = kit("stories", plan)
    assert_equal 0, code, out
  end

  def test_earlier_versions_and_the_other_form_of_a_contract_are_not_second_definitions
    numbered_requirements
    write("requirements/11-api-design/history/v1/orders.openapi.yaml", API_CONTRACT)
    write("requirements/11-api-design/orders.openapi.json", JSON.generate(YAML.safe_load(API_CONTRACT)))
    out, code = kit("contract")
    assert_equal 0, code, out
    assert_includes out, "archiveOrder,POST"
    assert_includes out, "operations[1]"
  end

  # --- security decisions every contract operation must state ---

  def test_an_operation_missing_its_security_bounds_schema_or_owner_is_named
    write("requirements/api/bare.yaml", <<~YAML)
      openapi: 3.1.0
      info:
        title: Bare
        version: 1.0.0
      paths:
        /orders/{id}/archive:
          post:
            operationId: archiveOrder
            parameters:
              - name: per_page
                in: query
                schema:
                  type: integer
            responses:
              "200":
                description: ok
                content:
                  application/json: {}
    YAML
    out, code = kit("contract")
    assert_equal 1, code
    assert_includes out, "POST /orders/{id}/archive declares no security"
    assert_includes out, "parameter per_page has no maximum"
    assert_includes out, "200 response application/json has no schema"
    assert_includes out, "has a path parameter and no owner"
  end

  # --- security: the static scan and the brakeman step of check ---

  def test_the_security_scan_reports_risky_sinks_and_decides_nothing
    write("app/controllers/reports_controller.rb", "class ReportsController\n  def show\n    redirect_to params[:next]\n    Net::HTTP.get(URI(params[:url]))\n    YAML.load(params[:data])\n  end\nend\n")
    out, code = kit("security")
    assert_equal 0, code
    assert_includes out, "security: 3 findings in 1 file"
    assert_includes out, "redirect to a value from the request"
    assert_includes out, "outbound HTTP call"
    assert_includes out, "unsafe deserialization"
  end

  def test_the_security_scan_reports_web_sinks_in_views_and_javascript
    write("app/views/pages/show.html.erb", "<a href=\"/x\" target=\"_blank\">x</a>\n<%== @note %>\n")
    write("app/javascript/controllers/hello_controller.js", "el.innerHTML = params.text;\nlocalStorage.setItem('token', t);\n")
    write("app/models/order.rb", "scope :search, ->(q) { where(\"name = '\#{q}'\") }\n")
    out, code = kit("security", "app")
    assert_equal 0, code
    assert_includes out, "link opens a new tab"
    assert_includes out, "DOM XSS: set textContent"
    assert_includes out, "browser storage written"
    assert_includes out, "query built from a string or from input"
  end

  def test_the_security_scan_reports_csrf_jwt_storage_and_host_sinks
    write("app/controllers/api_controller.rb", "class ApiController\n  skip_forgery_protection\n  payload = JWT.decode(token, key).first\n  Document.attach(public: true)\n  url = request.host + '/x'\n  render params[:page]\nend\n")
    out, code = kit("security", "app")
    assert_equal 0, code
    assert_includes out, "forgery protection skipped"
    assert_includes out, "JWT decoded without an algorithm list"
    assert_includes out, "file or bucket made public"
    assert_includes out, "host taken from the request"
    assert_includes out, "template chosen from the request"
  end

  def test_the_application_checks_flag_missing_production_settings
    write("config/application.rb", "module App; end\n")
    write("config/environments/production.rb", "Rails.application.configure do\n  config.enable_reloading = false\nend\n")
    out, code = kit("security")
    assert_equal 0, code
    assert_includes out, "force_ssl not set"
    assert_includes out, "config.hosts not set"
    assert_includes out, "no content security policy file"
  end

  def test_gem_conditional_sinks_apply_only_when_the_gem_is_in_the_gemfile
    write("app/models/directory.rb", "ldap = Net::LDAP.new\nldap.search(filter: \"(uid=\#{params[:u]})\")\n")
    out, _ = kit("security", "app")
    refute_includes out, "LDAP filter built from a string"
    write("Gemfile", "gem \"net-ldap\"\n")
    out, _ = kit("security", "app")
    assert_includes out, "LDAP filter built from a string"
  end

  def test_the_security_scan_reports_the_secure_code_review_categories
    write("app/services/import_service.rb", [
      "data = YAML.unsafe_load(params[:body])",
      "ctx.verify_mode = OpenSSL::SSL::VERIFY_NONE",
      "Zip::File.open(path) { |zip| zip.each { |e| e.extract } }",
      "Rails.logger.info \"login token \#{token}\"",
      "AWS_KEY = \"AKIAIOSFODNN7EXAMPLE\"",
      "@order = Order.find(params[:id])"
    ].join("\n") + "\n")
    out, code = kit("security", "app")
    assert_equal 0, code
    assert_includes out, "deserialization: YAML.safe_load and JSON.parse only"
    assert_includes out, "TLS certificate check disabled"
    assert_includes out, "zip slip"
    assert_includes out, "secret written to the log"
    assert_includes out, "secret key or token shape in code"
    assert_includes out, "IDOR: check it belongs to the caller"
  end

  def test_check_fails_when_brakeman_is_in_the_application_and_gives_no_report
    write("bin/brakeman", "#!/usr/bin/env ruby\n")
    out, code = kit("check")
    assert_equal 1, code
    assert_includes out, "error: brakeman did not produce a report"
  end

  # --- run: guidance, the vendor stage map ---

  def test_guidance_names_the_vendor_files_of_a_task_at_its_stage
    started_run
    out, code = kit("run", "guidance", "US-001", "T005", "--stage", "implement")
    assert_equal 0, code
    assert_includes out, "guidance[2]{stage,file,state}:"
    assert_includes out, "  implement,.claude/skills/vendor--design-doctrine/SKILL.md,missing; run sync"
    assert_includes out, "  implement,.claude/skills/vendor--design-screen/SKILL.md,missing; run sync"
    out, = kit("run", "guidance", "US-001", "T004", "--stage", "implement")
    assert_includes out, "guidance: 0 vendor files for US-001 at implement"
  end

  def test_guidance_for_the_review_stage_and_the_plan_of_a_story
    started_run
    out, = kit("run", "guidance", "US-001", "T004", "--stage", "review")
    assert_includes out, "  review,.claude/vendors/rails_best_practices/README.md,missing; run sync"
    out, = kit("run", "guidance", "US-001", "--stage", "plan")
    assert_includes out, "  plan,.claude/vendors/rails_best_practices/README.md,missing; run sync"
  end

  def test_guidance_says_read_once_the_file_is_there_and_refuses_bad_input
    started_run
    write(".claude/vendors/rails_best_practices/README.md", "# rbp\n")
    out, = kit("run", "guidance", "US-001", "T004", "--stage", "review")
    assert_includes out, "  review,.claude/vendors/rails_best_practices/README.md,read"
    assert_equal 2, kit("run", "guidance", "US-001", "T004").last
    assert_equal 1, kit("run", "guidance", "US-009", "--stage", "plan").last
    assert_equal 1, kit("run", "guidance", "US-001", "T099", "--stage", "plan").last
  end

  def test_the_stage_map_has_the_three_stages_and_the_agent_table_is_unchanged
    assert_equal %w[plan implement review], Kit::Routing.rows("Vendor stage map").map(&:first).uniq
    assert_equal "model-agent", Kit::Routing.rows("Table").find { |target, _| target == "app/models/**/*" }.last
  end

  def test_active_agent_files_go_to_the_active_agent
    agent_for = lambda do |file|
      Kit::Routing.rows("Table").find { |target, _| Kit::Routing.matches?(target, [file], "") }&.last
    end

    %w[app/agents/submission_triage_agent.rb app/agents/admin/report_agent.rb app/agent_tools/entity_tools.rb
       app/views/agents/submission_triage/classify.text.erb].each { |file| assert_equal "active-agent", agent_for.(file), file }
    assert_equal "rspec-agent", agent_for.("spec/agents/submission_triage_agent_spec.rb")
    assert_equal "mailer-agent", agent_for.("app/views/agent_mailer/created.html.erb")
    assert_nil agent_for.("app/views/agents/index.html.erb"), "pages of an ordinary AgentsController"
  end

  # --- run: status of one story, report ---

  def test_status_of_one_story_lists_its_tasks
    started_run
    out, code = kit("run", "status", "US-001")
    assert_equal 0, code
    assert_includes out, "tasks[6]{id,phase,parallel,agent,status,attempts,files}:"
    assert_includes out, "  T003,\"Phase 2: Foundational\",true,rspec-agent,pending,0,spec/models/order_spec.rb"
    assert_includes kit("run", "status", "US-002").first, "tasks: 0 tasks read yet"
  end

  def test_report_shows_use_cases_built_and_the_trace
    started_run
    out, code = kit("run", "report")
    assert_equal 0, code
    assert_includes out, "use_cases[1]{id,state,stories}:"
    assert_includes out, "  UC-01,partly built,US-001=waiting US-002=waiting US-003=waiting"
    refute_includes out, "trace["
    out, = kit("run", "report", "--trace")
    assert_includes out, "trace[6]{use_cases,story,task,status,files}:"
    assert_includes out, "  UC-01,US-001,T004,pending,app/models/order.rb"
  end
end
