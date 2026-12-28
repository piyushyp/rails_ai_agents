# frozen_string_literal: true

require "json"

module Kit
  # The data model in requirements/data-model, written by the requirements kit and implemented here.
  # Read as text, never executed. Five forms:
  #   *.sql          PostgreSQL CREATE TABLE statements; an entity is a table
  #   *.md           a tech spec or data dictionary: each fenced sql block is read as *.sql; each table whose
  #                  header starts "| Entity | Attribute |" names the entities in its first column
  #   *.puml         a PlantUML entity diagram: each entity "X" { ... } block is an entity
  #   *.schema.json  JSON Schema of a document; its title names the collection, an entity is a collection
  # A story names its entities in the "Data Entities" field, by the same names.
  class DataModel
    DIR = "requirements/data-model"
    TABLE = /^\s*CREATE\s+TABLE\s+(?:IF\s+NOT\s+EXISTS\s+)?"?(\w+)"?\s*\(/i
    END_TABLE = /^\s*\);/
    SQL_BLOCK = /^```sql[ \t]*\n(.*?)^```/m
    PUML_ENTITY = /^\s*(?:entity|class|table)\s+(?:"([^"]+)"|(\w+))(?:\s+as\s+(\w+))?\s*\{/
    PUML_END = /^\s*\}/
    DICTIONARY_HEADER = /^\|\s*Entity\s*\|\s*Attribute\s*\|/i
    SEPARATOR = /^\|[\s:|-]+\|\s*$/
    Entity = Struct.new(:name, :kind, :file, :text, keyword_init: true)

    attr_reader :dir, :problems

    def initialize(root:, dir: DIR)
      @root = root
      @dir = dir
      @problems = []
      @entities = {}
      load_files
    end

    def exists?
      File.directory?(File.join(@root, @dir))
    end

    def entities
      @entities.values
    end

    def find(name)
      @entities[name]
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

    # The rows of each data dictionary table, grouped by the entity they name in the first column.
    def load_dictionary(file, text)
      rows = Hash.new { |hash, name| hash[name] = [] }
      inside = false
      text.each_line do |line|
        if line.match?(DICTIONARY_HEADER)
          inside = true
          next
        end
        next inside = false unless line.start_with?("|")
        next if line.match?(SEPARATOR) || !inside

        name = line.split("|")[1].to_s.delete("*`").strip
        rows[name] << line unless name.empty?
      end
      rows.each { |name, lines| add(name, "entity", file, lines.join) }
    end

    # Each entity block of a PlantUML diagram: the alias when there is one, else the name.
    def load_puml(file, text)
      lines = text.lines
      lines.each_with_index do |line, index|
        next unless (match = line.match(PUML_ENTITY))

        close = lines[index..].index { |candidate| candidate.match?(PUML_END) }
        block = lines[index..(close ? index + close : -1)].join
        add(match[3] || match[1] || match[2], "entity", file, block)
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

      @entities[name] = Entity.new(name: name, kind: kind, file: file, text: text)
    end

    def problem(file, text)
      @problems << [file, text]
    end
  end
end
