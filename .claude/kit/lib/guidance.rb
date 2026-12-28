# frozen_string_literal: true

require_relative "routing"

module Kit
  # The vendor files a handoff names, by stage. The map is the "Vendor stage map" section of routing.md.
  class Guidance
    SECTION = "Vendor stage map"
    STAGES = %w[plan implement review].freeze

    def initialize(path: Routing::PATH)
      @path = path
    end

    # The files of the map for this stage whose target matches the task's files or text. Each file once, in map order.
    def files_for(stage, files:, text:)
      Routing.rows(SECTION, path: @path).filter_map do |row_stage, target, file|
        file if row_stage == stage && Routing.matches?(target, files, text)
      end.uniq
    end
  end
end
