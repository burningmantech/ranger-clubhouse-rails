# frozen_string_literal: true

class Admin::SettingsController < ApplicationController
  layout "admin"

  authorize_role Role::ADMIN

  before_action :set_tech_ninja
  before_action :set_setting, only: [:edit, :update]

  BOOL_OPTIONS = [
    ["true", true],
    ["false", false]
  ].freeze

  def index
    @form = SettingsSearchForm.new(filter: params[:filter])
    @settings = Setting.find_for_query(filter: @form.filter)
    @groups = @settings.group_by(&:group).sort_by { |group, _| Setting::GROUPS.fetch(group) }
    # The setting just saved, which the page scrolls to; any other value is ignored.
    @focus_setting = @settings.map(&:name).find { |name| name == params[:setting] }
  end

  def edit
    @filter = params[:filter]
  end

  def update
    @filter = params[:filter]
    old_value = @setting.value
    if @setting.update(params.expect(setting: [:value]))
      log_change(old_value) if @setting.saved_change_to_value?
      cache_delete("*")
      flash[:success] = "Setting updated."
      redirect_to action: :index, params: { filter: @filter, setting: @setting.name }
      return
    end

    render action: :edit, status: :unprocessable_entity
  end

  private

  # The shape the Daily Report reads (data["value"] is [old, new]). A credential's
  # values are never stored: the action log is read far more widely than the setting.
  def log_change(old_value)
    values = @setting.is_credential ? Array.new(2, "[redacted]") : [old_value, @setting.value]
    ActionLog.record(Current.person, "setting-update", nil, { "name" => @setting.name, "value" => values })
  end

  def set_tech_ninja
    @is_tech_ninja = current_user.has_role?(Role::TECH_NINJA)
    true
  end

  def set_setting
    @setting = Setting.find(params.expect!(:id))
    unless @setting
      redirect_to admin_settings_path, error: "Setting not found."
      return false
    end

    if @setting.is_credential && !@is_tech_ninja
      redirect_to admin_settings_path, error: "You are not authorized to access that setting."
      return false
    end
    true
  end
end
