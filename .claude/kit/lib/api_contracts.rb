# frozen_string_literal: true

require "date"
require "json"
require "pathname"
require "time"
require "yaml"
require_relative "folders"

module Kit
  # The API contracts in requirements/api, written by the requirements kit and implemented here.
  # Forms: a YAML or JSON file holding one API document; a Markdown tech spec with fenced yaml or json blocks,
  # each an API document (blocks with no "openapi" or "swagger" key are ignored).
  # Accepted versions: OpenAPI 3.1.x and 3.2.x, and Swagger 2.0. OpenAPI 3.0 is named as a problem.
  # A $ref may point into another file of the folder: "_shared.openapi.yaml#/components/...".
  # Reads the files only: no network, no code generation. It checks the structure this kit depends on, and the
  # security decisions every operation must state (see operation_problems), not the whole schema of any version.
  # Not checked: the folder history/, which keeps earlier versions, and a YAML file beside a JSON file of the same
  # name, which is the same contract in its other form.
  class ApiContracts
    HISTORY = "history/"
    METHODS = %w[get put post delete patch head options trace].freeze
    FILE = /\.(ya?ml|json|md)\z/
    VERSION = /\A3\.[12]\.\d+\z/
    BLOCK = /^```(ya?ml|json)[ \t]*\n(.*?)^```/m
    DOCUMENT_KEY = /^\s*"?(openapi|swagger)"?\s*:/
    BOUNDED = /\A(per_page|page_size|limit|size)\z/i
    Operation = Struct.new(:id, :method, :path, :file, :summary, :node, :doc, keyword_init: true)

    attr_reader :dir, :problems

    def initialize(root:, dir: nil)
      @root = root
      @dir = dir || Folders.pick(root, Folders::API)
      @problems = []
      @operations = {}
      @documents = {}
      load_files
    end

    def exists?
      File.directory?(File.join(@root, @dir))
    end

    def operations
      @operations.values
    end

    def find(id)
      @operations[id]
    end

    # The operation's summary, parameters, request body and responses, with every $ref replaced by what it points to.
    def slice(operation)
      resolve(operation.node.slice("summary", "parameters", "requestBody", "responses"), operation.file, operation.doc, [])
    end

    private

    def load_files
      return unless exists?

      Dir.glob("**/*", base: File.join(@root, @dir)).sort.each do |path|
        next if path.start_with?(HISTORY)
        next unless path.match?(FILE) && File.file?(File.join(@root, @dir, path))

        load_file(File.join(@dir, path))
      end
    end

    def load_file(path)
      full = File.join(@root, path)
      if path.end_with?(".md")
        markdown_sources(File.read(full)).each do |doc, error|
          next problem(path, "is not valid YAML or JSON: #{error}") if error

          check_document(path, doc)
        end
        return
      end

      doc, error = parse(File.read(full), path.end_with?(".json"))
      return problem(path, "is not valid YAML or JSON: #{error}") if error

      @documents[path] = doc
      check_document(path, doc) unless path.match?(/\.ya?ml\z/) && File.exist?(full.sub(/\.ya?ml\z/, ".json"))
    end

    # The API blocks of a Markdown tech spec, each parsed on its own.
    def markdown_sources(text)
      text.scan(BLOCK).filter_map do |language, body|
        parse(body, language == "json") if body.match?(DOCUMENT_KEY)
      end
    end

    def check_document(path, doc)
      return problem(path, "is not an object") unless doc.is_a?(Hash)

      version = doc["openapi"].to_s
      swagger = doc["swagger"].to_s
      supported = version.match?(VERSION) || swagger == "2.0"
      found = version.empty? ? (swagger.empty? ? "none" : "swagger #{swagger}") : version
      problem(path, "openapi must be 3.1.x or 3.2.x, or swagger 2.0, found #{found}") unless supported
      info = doc["info"].is_a?(Hash) ? doc["info"] : {}
      %w[title version].each { |key| problem(path, "info.#{key} is missing") if info[key].to_s.empty? }
      paths = doc["paths"].is_a?(Hash) ? doc["paths"] : {}
      shared = doc["components"].is_a?(Hash) || doc["definitions"].is_a?(Hash)
      return problem(path, "has no paths") if paths.empty? && !shared

      paths.each do |route, item|
        next unless item.is_a?(Hash)

        item.each { |verb, node| add(path, doc, route, verb, node) if METHODS.include?(verb) }
      end
    end

    def parse(text, json)
      doc = json ? JSON.parse(text) : YAML.safe_load(text, aliases: true, permitted_classes: [Date, Time])
      [doc, nil]
    rescue JSON::ParserError, Psych::Exception => error
      [nil, error.message.lines.first.to_s.strip]
    end

    def add(file, doc, route, verb, node)
      node = {} unless node.is_a?(Hash)
      label = "#{verb.upcase} #{route}"
      id = node["operationId"].to_s
      return problem(file, "#{label} has no operationId") if id.empty?
      return problem(file, "#{label} has no responses") unless node["responses"].is_a?(Hash) && !node["responses"].empty?
      return problem(file, "operationId #{id} is used twice, first in #{@operations[id].file}") if @operations.key?(id)

      @operations[id] = Operation.new(id: id, method: verb.upcase, path: route, file: file,
                                      summary: node["summary"].to_s, node: node, doc: doc)
      operation_problems(file, doc, label, route, node)
    end

    # The security decisions an operation must state, so that a missing one is seen at design, not after release:
    #   security   the operation's own, or a root one; security: [] written on purpose for a public operation (API2, API5)
    #   bounds     a page or limit parameter has a maximum (API4)
    #   schemas    every 2xx response with content names its schema, so the fields it returns are listed (API3)
    #   owner      a path with an object id names its owner field in x-owner (API1)
    def operation_problems(file, doc, label, route, node)
      problem(file, "#{label} declares no security: set security on it, or security: [] for a public operation") unless node.key?("security") || doc.key?("security")
      parameters = node["parameters"].is_a?(Array) ? node["parameters"] : []
      parameters.each do |param|
        next unless param.is_a?(Hash) && !param.key?("$ref") && param["name"].to_s.match?(BOUNDED)

        schema = param["schema"].is_a?(Hash) ? param["schema"] : {}
        next if schema.key?("maximum") || schema.key?("maxItems")

        problem(file, "#{label} parameter #{param['name']} has no maximum")
      end
      node["responses"].each do |code, response|
        next unless code.to_s.start_with?("2") && response.is_a?(Hash) && response["content"].is_a?(Hash)

        response["content"].each do |media, body|
          next if body.is_a?(Hash) && body.key?("schema")

          problem(file, "#{label} #{code} response #{media} has no schema")
        end
      end
      return unless route.include?("{") && !node.key?("x-owner")

      problem(file, "#{label} has a path parameter and no owner: set x-owner to the field that holds the owner")
    end

    # Replaces every local or same-folder $ref. `file` is the file the value sits in, `doc` its document.
    def resolve(value, file, doc, seen)
      case value
      when Hash
        ref = value["$ref"]
        return value.to_h { |key, item| [key, resolve(item, file, doc, seen)] } unless ref.is_a?(String)

        where, pointer = ref.split("#", 2)
        return value.to_h { |key, item| [key, resolve(item, file, doc, seen)] } if where.to_s.match?(/\A[a-z][a-z0-9+.-]*:/i)

        target_file = where.to_s.empty? ? file : Pathname.new(File.dirname(file)).join(where).cleanpath.to_s
        target_doc = where.to_s.empty? ? doc : @documents[target_file]
        return { "$ref" => ref } if target_doc.nil?

        key = "#{target_file}##{pointer}"
        return { "$ref" => ref } if seen.include?(key)

        target = pointer.to_s.delete_prefix("/").split("/").reduce(target_doc) { |node, step| node.is_a?(Hash) ? node[step] : nil }
        return { "$ref" => ref } if target.nil? && !pointer.to_s.empty?

        resolve(target.nil? ? target_doc : target, target_file, target_doc, seen + [key])
      when Array
        value.map { |item| resolve(item, file, doc, seen) }
      else
        value
      end
    end

    def problem(file, text)
      @problems << [file, text]
    end
  end
end
