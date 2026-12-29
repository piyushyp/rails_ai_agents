# frozen_string_literal: true

require "yaml"
require_relative "output"
require_relative "api_contracts"

module Kit
  # Shows one operation of the API contracts, for a handoff to an agent; or lists every operation.
  class Contract
    include Output

    HELP = <<~TEXT
      usage: #{BIN} contract [operationId]
        operationId  one operation: id, method, path, file and summary, then its parameters, request body and
                     responses as YAML, with local $ref values resolved
        no argument  every operation: id, method, path, file
      folder: requirements/api, else requirements/11-api-design (*.yaml, *.yml, *.json), OpenAPI 3.1 or 3.2,
              written by the requirements kit
      exit: 0 shown, 1 a contract has problems or the operation is unknown, 2 usage error
      examples:
        #{BIN} contract
        #{BIN} contract createOrder
    TEXT

    def initialize(out:, runner:, root:)
      @out = out
      @root = root
    end

    def run(args)
      return usage(HELP) if args.include?("--help")

      flag = args.find { |arg| arg.start_with?("-") }
      return unknown_flag(flag, "contract", []) if flag
      return usage_error("one operationId, or none to list them", "#{BIN} contract createOrder") if args.length > 1

      contracts = ApiContracts.new(root: @root)
      unless contracts.problems.empty?
        table("problems", %w[file problem], contracts.problems)
        return 1
      end
      args.empty? ? list(contracts) : show(contracts, args.first)
    end

    private

    def list(contracts)
      rows = contracts.operations.sort_by(&:id).map { |operation| [operation.id, operation.method, operation.path, operation.file] }
      table("operations", %w[id method path file], rows)
      @out.puts "help: no contracts yet; the requirements kit writes them to #{contracts.dir}" if rows.empty?
      0
    end

    def show(contracts, id)
      operation = contracts.find(id)
      unless operation
        @out.puts "error: no operation #{id} in #{contracts.dir}"
        @out.puts "help: #{BIN} contract lists the operations"
        return 1
      end

      @out.puts "operation: #{operation.id}"
      @out.puts "method: #{operation.method}"
      @out.puts "path: #{operation.path}"
      @out.puts "file: #{operation.file}"
      @out.puts "summary: #{flatten(operation.summary)}" unless operation.summary.empty?
      @out.puts YAML.dump(contracts.slice(operation)).sub(/\A---\s*\n/, "")
      0
    end
  end
end
