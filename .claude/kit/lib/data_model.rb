# frozen_string_literal: true

require "json"
require_relative "folders"

module Kit
  # The data model in requirements/data-model, written by the requirements kit and implemented here.
  # Read as text, never executed. Five forms:
  #   *.sql          PostgreSQL CREATE TABLE statements; an entity is a table
  #   *.md           a tech spec or data dictionary: each fenced sql block is read as *.sql; each table whose
  #                  header starts "| Entity | Attribute |" names the entities in its first column
  #   *.puml         a PlantUML entity diagram: each entity "X" { ... } block is an entity
  #   *.schema.json  JSON Schema of a document; its title names the collection, an entity is a collection
  # A story names its entities in the "Data Entities" field, by the same names, or by the table name of an
  # entity: `loan_decisions` finds LoanDecision. An entity may stand in a diagram and in a dictionary: it is one
  # entity, shown with both texts. Twice in the same form is a problem.
  class DataModel
    TABLE = /^\s*CREATE\s+TABLE\s+(?:IF\s+NOT\s+EXISTS\s+)?"?(\w+)"?\s*\(/i
    END_TABLE = /^\s*\);/
    SQL_BLOCK = /^```sql[ \t]*\n(.*?)^```/m
    PUML_ENTITY = /^\s*(?:entity|class|table)\s+(?:"([^"]+)"|(\w+))(?:\s+as\s+(\w+))?[^{\n]*\{/
    PUML_END = /^\s*\}/
    DICTIONARY_HEADER = /^\|\s*Entity\s*\|\s*Attribute\s*\|/i
    NAME_AND_TABLE = /\A(.*?)(?:\s*\((\w+)\))?\z/
    SEPARATOR = /^\|[\s:|-]+\|\s*$/
    Entity = Struct.new(:name, :kind, :file, :text, :forms, keyword_init: true)
    IRREGULAR = { "person" => "people", "child" => "children" }.freeze

    # The table of an entity, by the Rails rule: LoanDecision is loan_decisions.
    def self.table_name(entity)
      name = entity.gsub(/([a-z0-9])([A-Z])/, '\1_\2').tr(" ", "_").downcase
      IRREGULAR.each { |one, many| return name.sub(/#{one}\z/, many) if name.match?(/(\A|_)#{one}\z/) }
      return "#{name}es" if name.match?(/(s|x|z|ch|sh)\z/)

      name.match?(/[^aeiou]y\z/) ? "#{name.chop}ies" : "#{name}s"
    end

    attr_reader :dir, :problems

    def initialize(root:, dir: nil)
      @root = root
      @dir = dir || Folders.pick(root, Folders::DATA)
      @problems = []
      @entities = {}
      @aliases = {}
      load_files
    end

    def exists?
      File.directory?(File.join(@root, @dir))
    end

    def entities
      @entities.values
    end

    def find(name)
      @entities[name] || @aliases[name]
    end

    private

    def load_files
      return unless exists?

      Dir.glob("**/*", base: File.join(@root, @dir)).sort.each do |path|
        full = File.join(@root, @dir, path)
        next unless File.file?(full)

        relative = File.join(@dir, path)
        if path.end_with?(".sql")
          load_sql(relative, File.read(full))
        elsif path.end_with?(".md")
          load_markdown(relative, File.read(full))
        elsif path.end_with?(".puml", ".plantuml")
          load_puml(relative, File.read(full))
        elsif path.end_with?(".schema.json")
          load_document(relative, full)
        end
      end
    end

    def load_markdown(file, text)
      text.scan(SQL_BLOCK) { |(block)| load_sql(file, block) }
      load_dictionary(file, text)
    end

    # Each CREATE TABLE statement, from its first line to the line that closes it.
    def load_sql(file, text)
      lines = text.lines
      lines.each_with_index do |line, index|
        next unless (match = line.match(TABLE))

        close = lines[index..].index { |candidate| candidate.match?(END_TABLE) }
        statement = lines[index..(close ? index + close : -1)].join
        add(match[1], "table", file, statement)
      end
    end

    # The rows of each data dictionary table, grouped by the entity they name in the first column. The name may be
    # followed by its table: AccessReview (access_reviews).
    def load_dictionary(file, text)
      rows = Hash.new { |hash, name| hash[name] = [] }
      tables = {}
      inside = false
      text.each_line do |line|
        if line.match?(DICTIONARY_HEADER)
          inside = true
          next
        end
        next inside = false unless line.start_with?("|")
        next if line.match?(SEPARATOR) || !inside

        name, table = line.split("|")[1].to_s.delete("*`").strip.match(NAME_AND_TABLE).captures
        tables[name] ||= table
        rows[name] << line unless name.empty?
      end
      rows.each { |name, lines| add_entity(name, file, lines.join, "dictionary", [tables[name]]) }
    end

    # Each entity block of a PlantUML diagram, found by its name and by its alias. A quoted text that is no single
    # name is a label, and the alias is the name.
    def load_puml(file, text)
      lines = text.lines
      lines.each_with_index do |line, index|
        next unless (match = line.match(PUML_ENTITY))

        close = lines[index..].index { |candidate| candidate.match?(PUML_END) }
        block = lines[index..(close ? index + close : -1)].join
        name = match[1]&.match?(/\A\w+\z/) ? match[1] : match[3] || match[1] || match[2]
        add_entity(name, file, block, "diagram", [match[3]])
      end
    end

    def load_document(file, full)
      schema = JSON.parse(File.read(full))
      name = schema.is_a?(Hash) ? schema["title"].to_s : ""
      return problem(file, "has no title: the title names the collection") if name.empty?

      add(name, "collection", file, JSON.pretty_generate(schema))
    rescue JSON::ParserError => error
      problem(file, "is not valid JSON: #{error.message.lines.first.to_s.strip}")
    end

    def add(name, kind, file, text)
      return problem(file, "#{name} is defined twice, first in #{@entities[name].file}") if @entities.key?(name)

      @entities[name] = Entity.new(name: name, kind: kind, file: file, text: text, forms: [kind])
    end

    # An entity of a diagram or a dictionary. The other form of one that is known adds its text to it.
    def add_entity(name, file, text, form, others)
      known = @entities[name]
      return problem(file, "#{name} is defined twice, first in #{known.file}") if known && (known.kind != "entity" || known.forms.include?(form))

      if known
        known.forms << form
        known.file = "#{known.file}, #{file}"
        known.text = "#{known.text.chomp}\n\n#{text}"
      else
        known = @entities[name] = Entity.new(name: name, kind: "entity", file: file, text: text, forms: [form])
      end
      [*others.compact, DataModel.table_name(name)].each { |other| @aliases[other] ||= known }
    end

    def problem(file, text)
      @problems << [file, text]
    end
  end
end
