# frozen_string_literal: true

module Admin::SettingsHelper
  ScrollItem = Struct.new(:id, :title)

  def settings_scroll_items(groups)
    groups.map { |group, _| ScrollItem.new(settings_group_id(group), Setting::GROUPS.fetch(group)) }
  end

  def settings_group_id(group)
    "settings-#{group.to_s.dasherize}"
  end
end
