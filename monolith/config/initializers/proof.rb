# frozen_string_literal: true

# A monolith that cannot name its rulebook must not start: every answer is stored with that name.
Rails.application.config.after_initialize { Quoting::Rulebook.current_id if Rails.env.production? && !ENV["SECRET_KEY_BASE_DUMMY"] }
