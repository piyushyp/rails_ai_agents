# frozen_string_literal: true

module Kit
  # Where the requirements stand when nothing names a folder: this kit's own layout first, then the numbered
  # stages the requirements kit writes. The files are read where they are; nothing is copied.
  module Folders
    STORIES = %w[requirements/user-stories requirements/04-stories].freeze
    USE_CASES = %w[requirements/use-cases requirements/03-usecases].freeze
    API = %w[requirements/api requirements/11-api-design].freeze
    DATA = %w[requirements/data-model requirements/07-data-model].freeze

    # The first folder that exists, else the first of the list.
    def self.pick(root, folders)
      folders.find { |folder| File.directory?(File.join(root, folder)) } || folders.first
    end
  end
end
