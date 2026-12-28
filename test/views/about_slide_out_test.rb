# frozen_string_literal: true

require "test_helper"

# Page explanations ("About This Report", "How This Page Works") open in a
# slide-out via ui_about rather than a ui_disclosure card. No allowlist: every
# page uses the same helper, including pages arriving from open branches.
class AboutSlideOutTest < ActiveSupport::TestCase
  DISCLOSURE_ABOUT = /\bui_disclosure(?:\s*\(\s*|\s+)["'](?:About This Report|How This Page Works)["']/

  test "no template under app/views passes an About label to ui_disclosure" do
    offenders = Dir.glob(Rails.root.join("app/views/**/*.erb")).sort.filter_map do |path|
      next unless File.read(path, encoding: "UTF-8").match?(DISCLOSURE_ABOUT)

      Pathname(path).relative_path_from(Rails.root).to_s
    end

    assert_empty offenders, "Use ui_about instead of ui_disclosure for page explanations:\n" \
                            "#{offenders.join("\n")}"
  end
end
