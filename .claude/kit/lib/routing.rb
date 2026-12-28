# frozen_string_literal: true

module Kit
  # Reads the tables of .claude/orchestrator/routing.md: the agent table and the vendor stage map.
  module Routing
    PATH = File.expand_path("../../orchestrator/routing.md", __dir__)
    SEPARATOR = /\A:?-+:?\z/

    module_function

    # The rows of the table under a "## section" heading, as arrays of cell texts. The header row is left out.
    def rows(section, path: PATH)
      table = []
      inside = false
      header = false
      File.readlines(path, chomp: true).each do |line|
        if line.start_with?("## ")
          inside = line.delete_prefix("## ").strip == section
          header = true
          next
        end
        next unless inside && line.start_with?("|")

        cells = line.split("|").drop(1).map { |cell| cell.delete("`").strip }
        next if cells.all? { |cell| cell.match?(SEPARATOR) }

        if header
          header = false
        else
          table << cells
        end
      end
      table
    end

    # A target is a path pattern matched against the task's files, or `word: text` matched against its text.
    def matches?(target, files, text)
      word = target[/\Aword:\s*(.+)\z/, 1]
      return text.match?(/\b#{Regexp.escape(word)}/i) if word

      files.any? { |file| File.fnmatch?(target, file, File::FNM_PATHNAME | File::FNM_EXTGLOB) }
    end
  end
end
