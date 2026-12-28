# frozen_string_literal: true

module ProfilePolicyConcern
  extend ActiveSupport::Concern

  # Me > Profile's own voucher link, built but hidden for now (owner's ruling, 2026-12-28).
  # Set it to true to show the link.
  SHOW_VOUCHER_LINK = false

  included do
    attr_accessor :is_me

    helper_method :viewing_self?,
                  :can_edit_profile?,
                  :can_view_identity_basics?,
                  :can_view_contact_methods?,
                  :can_view_mailing_address?,
                  :can_view_camp?,
                  :can_view_voucher_sharing?,
                  :can_view_voucher_link?,
                  :can_view_clothing?,
                  :can_view_bmid?,
                  :can_view_languages?,
                  :can_view_emergency_contact_section?,
                  :should_show_emergency_contact_denial?,
                  :can_view_alert_preferences?,
                  :can_edit_alert_preferences?,
                  :can_upload_bmid_photo?
  end

  private

  def viewing_self?
    @is_me
  end

  def can_edit_profile?
    viewing_self? || has_role?([Role::ADMIN, Role::VC_INTERFACE])
  end

  def can_view_identity_basics?
    viewing_self? || has_role?([Role::ADMIN, Role::VC_INTERFACE]) || Current.event_management?
  end

  def can_view_contact_methods?
    viewing_self? || has_role?([Role::ADMIN, Role::VC_INTERFACE])
  end

  def can_view_mailing_address?
    viewing_self? || has_role?([Role::ADMIN, Role::VC_INTERFACE, Role::VIEW_PII])
  end

  def can_view_camp?
    can_view_identity_basics?
  end

  # A voucher vouches for a Ranger, so Me > Profile leaves it out for anyone else.
  # Staff still see and set it on Person > Profile, whatever the status.
  def can_view_voucher_sharing?
    !viewing_self? || Person::ACTIVE_STATUSES.include?(subject_person.status)
  end

  # Staff have the link on the person's Overview.
  def can_view_voucher_link?
    SHOW_VOUCHER_LINK && viewing_self? && can_view_voucher_sharing?
  end

  def can_view_clothing?
    can_view_identity_basics?
  end

  def can_view_bmid?
    can_view_identity_basics?
  end

  def can_view_languages?
    can_view_identity_basics?
  end

  def can_view_emergency_contact_section?
    viewing_self? || has_role?([Role::ADMIN, Role::VC_INTERFACE]) || Current.can_view_emergency_contact?
  end

  def should_show_emergency_contact_denial?
    !can_view_emergency_contact_section?
  end

  def can_view_alert_preferences?
    viewing_self? || Current.admin?
  end

  def can_edit_alert_preferences?
    viewing_self? || has_role?(Role::ADMIN)
  end

  def can_upload_bmid_photo?
    viewing_self? || has_role?([Role::ADMIN, Role::VC_INTERFACE])
  end
end
