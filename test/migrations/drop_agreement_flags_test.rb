# frozen_string_literal: true

require "test_helper"
require Rails.root.join("db/migrate/20261225000002_drop_agreement_flags.rb")

# The columns are gone already, so only the conversion that comes before the drop is run.
class DropAgreementFlagsTest < ActiveSupport::TestCase
  include AgreementFlagTestHelper

  SIGNED_AT = Time.zone.local(2026, 12, 24, 18, 0, 0)

  setup do
    PersonAgreement.delete_all
    ActionLog.delete_all
    add_agreement_flags

    @ranger = person(:active_ranger)
    @admin = person(:inactive_ranger)
  end

  teardown { remove_agreement_flags }

  test "a signature the old release took during the deploy is added with its date, signer and version" do
    Document.where(association_type: "agreement", association_key: "motorpool-policy").delete_all
    document = CreatePersonAgreement::MigrationDocument.create!(
      association_type: "agreement", association_key: "motorpool-policy", description: "Protocol", body: "<p>Text</p>",
      person_create_id: @admin.id, person_update_id: @admin.id, created_at: SIGNED_AT - 1.year, updated_at: SIGNED_AT - 1.day
    )
    flag_event(@ranger, 2026, signed_motorpool_agreement: true)
    sign("motorpool-policy", true, SIGNED_AT)
    flag_behavioral(@ranger)
    sign("behavioral-standards", true, SIGNED_AT, by: @admin)

    output = convert

    assert_equal [["behavioral-standards", 0, SIGNED_AT, @admin.id],
                  ["motorpool-policy", 2026, SIGNED_AT, @ranger.id]], signatures
    assert_equal document.updated_at, PersonAgreement.find_by(agreement_tag: "motorpool-policy").agreement_version
    assert_includes output, "motorpool-policy: 1 late signatures added, 0 removed since"
  end

  test "a signature removed since does not come back, and one recorded already is left alone" do
    flag_event(@ranger, 2026, asset_authorized: true, signed_nda: true)
    sign("radio-checkout-agreement", true, SIGNED_AT)
    sign("radio-checkout-agreement", false, SIGNED_AT + 1.hour, by: @admin)
    sign("dept-nda", true, SIGNED_AT)
    PersonAgreement.create!(person: @ranger, agreement_tag: "dept-nda", year: 2026)

    output = convert

    assert_equal [["dept-nda", 2026, nil, nil]], signatures
    assert_includes output, "radio-checkout-agreement: 0 late signatures added, 1 removed since"
  end

  private

  def convert = capture_io { DropAgreementFlags.new.send(:convert_late_signatures) }.first

  def sign(tag, signature, created_at, by: @ranger)
    log_row("agreement-signature", person_id: by.id, target_person_id: (@ranger.id unless by == @ranger), created_at:,
            data: { tag:, signature: })
  end

  def signatures
    PersonAgreement.order(:agreement_tag).pluck(:agreement_tag, :year, :signed_at, :signed_by_id)
  end
end
