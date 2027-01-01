# frozen_string_literal: true

module TurboHelper
  def turbo_empty_frame(target_id)
    turbo_stream.update(target_id, "")
  end
end
