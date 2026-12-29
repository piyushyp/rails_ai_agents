# frozen_string_literal: true

require_relative "api_contracts"
require_relative "data_model"

module Kit
  # Reads a sprint plan, the user stories it lists and the use cases they realise, and checks that the plan can be built.
  # The order of the plan is the build order. Links are checked, never used to reorder.
  # File layouts: .claude/orchestrator/intake.md
  class Sprint
    Story = Struct.new(:id, :order, :title, :status, :points, :needs, :use_cases, :operations, :entities, :file, keyword_init: true)

    STORY_ID = /US-\d+/
    USE_CASE_ID = /UC-\d+/
    PLAN_ITEM = /\A\s*(?:\d+[.)]|[-*])\s+(?:\[[ xX]\]\s+)?(US-\d+)\b/
    TABLE_ROW = /\A\|\s*([^|]+?)\s*\|\s*([^|]*?)\s*\|\s*\z/
    GATE = /^##\s+(?:\d+\.\s+)?Approval Gate\s*$(.*?)(?=^\#{1,2}\s|\z)/m
    GATE_STATUS = /^-?\s*Status:\s*(\w+)/
    PENDING = "Pending"
    INDEX = "backlog-index.md"
    INDEXED_OPERATIONS = /\b(?:delivers|calls):\s*([^·|]+)/

    attr_reader :title, :plan, :stories, :problems

    # `source` is the path of a sprint plan, or a list of story ids to build in that order.
    def initialize(source, root:)
      @root = root
      @problems = []
      @found = {}
      ids = read_plan(source)
      @stories = ids.uniq.each_with_index.map { |id, index| load_story(id, index + 1) }
      @contracts = ApiContracts.new(root: @root, dir: @api_dir)
      @model = DataModel.new(root: @root, dir: @data_dir)
      check(ids)
    end

    def sound?
      @problems.empty?
    end

    def done?(story)
      story.status.to_s.casecmp?("done")
    end

    private

    def read_plan(source)
      return ids_as_plan(source) if source.all? { |item| item.match?(/\A#{STORY_ID}\z/) }

      @plan = source.first
      text = File.read(File.expand_path(@plan, @root))
      @title = text[/^#\s+(.+)$/, 1]&.strip || File.basename(@plan, ".*")
      pick_folders(text)
      gate = text[GATE, 1]
      @gate = gate && (gate[GATE_STATUS, 1] || "unreadable")
      planned_ids(text)
    end

    # The folders the plan names, else the default ones.
    def pick_folders(text)
      @stories_dir = text[/^Stories:\s*(\S+)/i, 1] || Folders.pick(@root, Folders::STORIES)
      @use_cases_dir = text[/^Use cases:\s*(\S+)/i, 1] || Folders.pick(@root, Folders::USE_CASES)
      @api_dir = text[/^API:\s*(\S+)/i, 1] || Folders.pick(@root, Folders::API)
      @data_dir = text[/^Data:\s*(\S+)/i, 1] || Folders.pick(@root, Folders::DATA)
    end

    # The stories in build order: the rows of the table "kind | id | ..." when the plan has one, else its list lines.
    # With the table, lists are notes, such as which stories of another sprint are needed.
    def planned_ids(text)
      column = nil
      table = false
      ids = text.lines.filter_map do |line|
        next column = nil unless line.start_with?("|")

        cells = line.strip.delete_prefix("|").delete_suffix("|").split("|").map { |cell| cell.strip.downcase }
        if cells.include?("kind") && cells.include?("id")
          table = true
          column = cells.index("id")
          next
        end
        cells[column].to_s[/us-\d+/]&.upcase if column
      end
      table ? ids : text.lines.filter_map { |line| line[PLAN_ITEM, 1] }
    end

    def ids_as_plan(ids)
      @title = "Stories #{ids.join(', ')}"
      pick_folders("")
      ids
    end

    def load_story(id, order)
      files = story_files(id)
      return Story.new(id: id, order: order, title: "", status: "", points: "", needs: [], use_cases: [], operations: [], entities: []) if files.length != 1

      text = File.read(File.join(@root, files.first))
      fields = text.lines.filter_map { |line| line.match(TABLE_ROW)&.captures }.to_h { |name, value| [name.downcase, value] }
      Story.new(id: id, order: order, file: files.first,
                title: text[/^#\s+#{id}:?\s*(.+)$/, 1].to_s.strip,
                status: fields["status"].to_s, points: fields["story points"].to_s,
                needs: fields["dependencies"].to_s.scan(STORY_ID).uniq - [id],
                use_cases: fields["use cases"].to_s.scan(USE_CASE_ID).uniq, operations: operations_in(text), entities: entities_in(text))
    end

    def story_files(id)
      @found[id] ||= Dir.glob("**/#{id}*.md", base: File.join(@root, @stories_dir))
                        .select { |path| File.basename(path).match?(/\A#{id}(?!\d)/) }
                        .map { |path| File.join(@stories_dir, path) }.sort
    end

    def use_cases
      @use_cases ||= Dir.glob("**/*.md", base: File.join(@root, @use_cases_dir)).sort.each_with_object({}) do |path, found|
        ids = File.basename(path).scan(/\A#{USE_CASE_ID}/)
        ids += File.read(File.join(@root, @use_cases_dir, path)).scan(/^\#{1,6}\s+(#{USE_CASE_ID})\b/).flatten
        ids.each { |id| found[id] ||= File.join(@use_cases_dir, path) }
      end
    end

    def check(ids)
      problem("-", "the sprint plan lists no stories") if ids.empty?
      problem("-", "the sprint plan is not approved: its Approval Gate is #{@gate}") if @gate && @gate != "APPROVED"
      ids.tally.each { |id, count| problem(id, "is listed #{count} times in the sprint plan") if count > 1 }
      @stories.each do |story|
        next missing_file(story) unless story.file

        check_pin(story) unless done?(story)
        story.needs.each { |need| check_need(story, need) }
        story.operations.each { |id| check_operation(story, id) }
        story.entities.each { |name| check_entity(story, name) }
        story.use_cases.each do |id|
          problem(story.id, "realises #{id}, which has no use case under #{@use_cases_dir}") unless use_cases.key?(id)
        end
      end
      @contracts.problems.each { |file, text| problem(file, text) }
      @model.problems.each { |file, text| problem(file, text) }
      check_unclaimed
      circles.each { |circle| problem(circle.first, "circle of stories that need each other: #{circle.join(' -> ')}") }
    end

    # The API operations a story names, in its "API Operations" field: "None", "Pending" or a list of operationIds.
    def operations_in(text)
      fields = text.lines.filter_map { |line| line.match(TABLE_ROW)&.captures }.to_h { |name, value| [name.downcase, value] }
      value = fields["api operations"].to_s.delete("`")
      return [] if value.strip.empty? || value.strip.casecmp?("none")
      return [PENDING] if value.match?(/\A\s*pending\b/i)

      value.split(/[\s,]+/).reject(&:empty?)
    end

    def claimed_operations
      return [] unless File.directory?(File.join(@root, @stories_dir))

      Dir.glob("**/*.md", base: File.join(@root, @stories_dir)).flat_map { |path| operations_in(File.read(File.join(@root, @stories_dir, path))) } + indexed_operations
    end

    # The operations the story index gives to stories, also to those of later sprints that have no file yet.
    def indexed_operations
      index = File.join(@root, @stories_dir, INDEX)
      return [] unless File.exist?(index)

      File.read(index).scan(INDEXED_OPERATIONS).flatten.flat_map { |names| names.split(/[\s,]+/) }
    end

    # The tables or collections a story names in its "Data Entities" field: "None" or a list of names.
    def entities_in(text)
      fields = text.lines.filter_map { |line| line.match(TABLE_ROW)&.captures }.to_h { |name, value| [name.downcase, value] }
      value = fields["data entities"].to_s.delete("`")
      return [] if value.strip.empty? || value.strip.casecmp?("none")

      value.split(/[\s,]+/).reject(&:empty?)
    end

    # An entity a story names must be in the data model.
    def check_entity(story, name)
      problem(story.id, "uses data entity #{name}, which is not in #{@data_dir}") unless @model.find(name)
    end

    # An operation a story uses must be in the contracts.
    def check_operation(story, id)
      return problem(story.id, "has API Operations Pending: its API is not designed yet") if id == PENDING

      problem(story.id, "uses API operation #{id}, which is not in #{@api_dir}") unless @contracts.find(id)
    end

    # Every contract operation must be used by some story, of this sprint or a later one, so nothing is specified for nothing.
    def check_unclaimed
      claimed = claimed_operations
      @contracts.operations.each do |operation|
        problem(operation.id, "is in #{operation.file} but no story uses it") unless claimed.include?(operation.id)
      end
    end

    def missing_file(story)
      count = story_files(story.id).length
      problem(story.id, count.zero? ? "has no story file under #{@stories_dir}" : "has #{count} story files: #{story_files(story.id).join(' ')}")
    end

    # A manifest beside the story says whether its sources are fixed. A plan with an Approval Gate promises one per story.
    def check_pin(story)
      manifest = File.join(@root, story.file.sub(/\.md\z/, ".manifest.yaml"))
      return (problem(story.id, "is not pinned: it has no manifest beside it") if @gate) unless File.exist?(manifest)

      state = File.read(manifest)[/^state:\s*["']?(\w+)/, 1] || "unreadable"
      problem(story.id, "is not pinned: its manifest says #{state}") unless state == "pinned"
    end

    def check_need(story, need)
      needed = @stories.find { |other| other.id == need }
      if needed
        problem(story.id, "is placed before #{need}, which it needs") if needed.order > story.order
      elsif story_files(need).empty?
        problem(story.id, "needs #{need}, which has no story file under #{@stories_dir}")
      elsif !done?(outside(need))
        problem(story.id, "needs #{need}, which is not in this sprint and not Done")
      end
    end

    # A story that is needed but not part of the plan.
    def outside(id)
      @outside ||= {}
      @outside[id] ||= load_story(id, nil)
    end

    def needs_of(id)
      story = @stories.find { |other| other.id == id }
      story ||= outside(id) unless story_files(id).empty?
      story ? story.needs : []
    end

    # Each circle once, as the path that closes it.
    def circles
      found = []
      state = {}
      walk = lambda do |id, path|
        next found << (path[path.index(id)..] + [id]) if state[id] == :open
        next if state[id]

        state[id] = :open
        needs_of(id).each { |need| walk.call(need, path + [id]) }
        state[id] = :closed
      end
      @stories.each { |story| walk.call(story.id, []) }
      found
    end

    def problem(story, text)
      @problems << [story, text]
    end
  end
end
