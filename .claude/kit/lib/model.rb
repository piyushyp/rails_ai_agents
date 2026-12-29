# frozen_string_literal: true

require_relative "output"
require_relative "data_model"

module Kit
  # Shows one entity of the data model, for a migration or a model; or lists every entity.
  class Model
    include Output

    HELP = <<~TEXT
      usage: #{BIN} model [entity]
        entity       one table, entity or collection: kind, file, then its text in the design; an entity is also
                     found by its table name (loans finds Loan)
        no argument  every entity: name, kind, file
      folder: requirements/data-model, else requirements/07-data-model; *.sql (PostgreSQL CREATE TABLE), *.md
              (data dictionary), *.puml (entity diagram) and *.schema.json (JSON Schema, title = collection)
      exit: 0 shown, 1 a file has problems or the entity is unknown, 2 usage error
      examples:
        #{BIN} model
        #{BIN} model orders
    TEXT

    def initialize(out:, runner:, root:)
      @out = out
      @root = root
    end

    def run(args)
      return usage(HELP) if args.include?("--help")

      flag = args.find { |arg| arg.start_with?("-") }
      return unknown_flag(flag, "model", []) if flag
      return usage_error("one entity name, or none to list them", "#{BIN} model orders") if args.length > 1

      model = DataModel.new(root: @root)
      unless model.problems.empty?
        table("problems", %w[file problem], model.problems)
        return 1
      end
      args.empty? ? list(model) : show(model, args.first)
    end

    private

    def list(model)
      rows = model.entities.sort_by(&:name).map { |entity| [entity.name, entity.kind, entity.file] }
      table("entities", %w[name kind file], rows)
      0
    end

    def show(model, name)
      entity = model.find(name)
      unless entity
        @out.puts "error: no entity #{name} in #{model.dir}"
        @out.puts "help: #{BIN} model lists the entities"
        return 1
      end

      @out.puts "entity: #{entity.name}"
      @out.puts "kind: #{entity.kind}"
      @out.puts "file: #{entity.file}"
      @out.puts entity.text
      0
    end
  end
end
