# frozen_string_literal: true

require "test_helper"
require Rails.root.join("db/migrate/20261225000001_create_person_agreement.rb")

# The table is there already, so only the conversion and down's flag restoration
# are run.
class CreatePersonAgreementTest < ActiveSupport::TestCase
  MIGRATION = CreatePersonAgreement

  setup do
    PersonAgreement.delete_all
    PersonEvent.delete_all
    ActionLog.delete_all
    Document.delete_all
    MIGRATION::MigrationPerson.update_all(behavioral_agreement: false)

    @ranger = person(:active_ranger)
    @other = person(:echelon_ranger)
    @admin = person(:inactive_ranger)
  end

  test "converts every log shape including string ids, string years, and mixed flag values" do
    t_event_create = Time.zone.local(2020, 6, 1, 10, 0, 0)
    t_event_update = Time.zone.local(2026, 5, 2, 11, 0, 0)
    t_person_create = Time.zone.local(2022, 4, 3, 12, 0, 0)
    t_person_update = Time.zone.local(2023, 7, 4, 13, 0, 0)
    t_agreement_self = Time.zone.local(2026, 8, 5, 14, 0, 0)
    t_agreement_admin = Time.zone.local(2026, 8, 6, 15, 0, 0)

    # person-event-create: string ids and year, mixed boolean/string values
    flag_event(@ranger, 2020, signed_motorpool_agreement: true, signed_personal_vehicle_agreement: true)
    log_row("person-event-create", person_id: @ranger.id, target_person_id: @ranger.id, created_at: t_event_create,
            data: {
              person_id: @ranger.id.to_s,
              year: "2020",
              asset_authorized: false,
              signed_motorpool_agreement: true,
              signed_personal_vehicle_agreement: "1"
            })

    # person-event-update: [0, true] with string values inside person_id:year
    flag_event(@ranger, 2026, asset_authorized: true, signed_nda: true)
    log_row("person-event-update", person_id: @ranger.id, target_person_id: @ranger.id, created_at: t_event_update,
            data: {
              asset_authorized: [0, true],
              signed_nda: ["0", "1"],
              "person_id:year" => { person_id: @ranger.id.to_s, year: "2026" }
            })

    # person-create: lifetime behavioral_agreement as 1
    flag_behavioral(@ranger)
    log_row("person-create", person_id: @ranger.id, target_person_id: @ranger.id, created_at: t_person_create,
            data: { behavioral_agreement: 1 })

    # person-update: lifetime behavioral_agreement as [false, true]
    flag_behavioral(@other)
    log_row("person-update", person_id: @admin.id, target_person_id: @other.id, created_at: t_person_update,
            data: { behavioral_agreement: [false, true] })

    # agreement-signature: self-signed (null target_person_id), year taken from created_at
    flag_event(@other, 2026, sandman_affidavit: true)
    log_row("agreement-signature", person_id: @other.id, target_person_id: nil, created_at: t_agreement_self,
            data: { tag: "sandman-affidavit", signature: true })

    # agreement-signature: Admin recorded for someone (target_person_id set)
    flag_event(@other, 2026, signed_motorpool_agreement: true)
    log_row("agreement-signature", person_id: @admin.id, target_person_id: @other.id, created_at: t_agreement_admin,
            data: { tag: "motorpool-policy", signature: 1 })

    convert

    assert_agreement(@ranger, "motorpool-policy", 2020, signed_at: t_event_create, signed_by_id: @ranger.id)
    assert_agreement(@ranger, "personal-vehicle-agreement", 2020, signed_at: t_event_create, signed_by_id: @ranger.id)
    assert_agreement(@ranger, "radio-checkout-agreement", 2026, signed_at: t_event_update, signed_by_id: @ranger.id)
    assert_agreement(@ranger, "dept-nda", 2026, signed_at: t_event_update, signed_by_id: @ranger.id)
    assert_agreement(@ranger, "behavioral-standards", 0, signed_at: t_person_create, signed_by_id: @ranger.id)
    assert_agreement(@other, "behavioral-standards", 0, signed_at: t_person_update, signed_by_id: @admin.id)
    assert_agreement(@other, "sandman-affidavit", 2026, signed_at: t_agreement_self, signed_by_id: @other.id)
    assert_agreement(@other, "motorpool-policy", 2026, signed_at: t_agreement_admin, signed_by_id: @admin.id)
    assert_equal 8, PersonAgreement.count
  end

  test "maps both behavioral-standards tag names in agreement-signature to lifetime year 0" do
    t_old = Time.zone.local(2024, 5, 1, 9, 0, 0)
    t_new = Time.zone.local(2026, 5, 1, 9, 0, 0)

    flag_behavioral(@ranger)
    log_row("agreement-signature", person_id: @ranger.id, target_person_id: nil, created_at: t_old,
            data: { tag: "behavioral-standards-agreement", signature: true })

    flag_behavioral(@other)
    log_row("agreement-signature", person_id: @other.id, target_person_id: nil, created_at: t_new,
            data: { tag: "behavioral-standards", signature: true })

    convert

    assert_agreement(@ranger, "behavioral-standards", 0, signed_at: t_old, signed_by_id: @ranger.id)
    assert_agreement(@other, "behavioral-standards", 0, signed_at: t_new, signed_by_id: @other.id)
  end

  test "sign, unsign, and sign again keeps the second signing across event types" do
    t1 = Time.zone.local(2026, 3, 1, 10, 0, 0)
    t2 = Time.zone.local(2026, 4, 1, 10, 0, 0)
    t3 = Time.zone.local(2026, 5, 1, 10, 0, 0)

    flag_event(@ranger, 2026, signed_motorpool_agreement: true)
    log_row("person-event-update", person_id: @ranger.id, target_person_id: @ranger.id, created_at: t1,
            data: { signed_motorpool_agreement: [0, true], "person_id:year" => { person_id: @ranger.id, year: 2026 } })
    log_row("person-event-update", person_id: @admin.id, target_person_id: @ranger.id, created_at: t2,
            data: { signed_motorpool_agreement: [1, false], "person_id:year" => { person_id: @ranger.id, year: 2026 } })
    log_row("agreement-signature", person_id: @admin.id, target_person_id: @ranger.id, created_at: t3,
            data: { tag: "motorpool-policy", signature: true })

    convert

    assert_agreement(@ranger, "motorpool-policy", 2026, signed_at: t3, signed_by_id: @admin.id)
  end

  test "two signed rows for one signing keeps the first" do
    t_first = Time.zone.local(2026, 6, 1, 10, 0, 0)
    t_second = Time.zone.local(2026, 6, 1, 10, 0, 2)

    flag_event(@ranger, 2026, sandman_affidavit: true)
    log_row("person-event-update", person_id: @ranger.id, target_person_id: @ranger.id, created_at: t_first,
            data: { sandman_affidavit: [0, 1], "person_id:year" => { person_id: @ranger.id, year: 2026 } })
    log_row("agreement-signature", person_id: @admin.id, target_person_id: @ranger.id, created_at: t_second,
            data: { tag: "sandman-affidavit", signature: true })

    convert

    assert_agreement(@ranger, "sandman-affidavit", 2026, signed_at: t_first, signed_by_id: @ranger.id)
  end

  test "flag decides existence: flag on with no log gets null metadata, flag off with log gets no row" do
    flag_event(@ranger, 2026, signed_motorpool_agreement: true)
    flag_event(@other, 2026, signed_motorpool_agreement: false)
    log_row("agreement-signature", person_id: @other.id, target_person_id: nil,
            created_at: Time.zone.local(2026, 7, 1, 12, 0, 0),
            data: { tag: "motorpool-policy", signature: true })

    output = capture_io { MIGRATION.new.send(:convert_agreements) }.first

    assert_agreement(@ranger, "motorpool-policy", 2026, signed_at: nil, signed_by_id: nil, agreement_version: nil)
    assert_nil PersonAgreement.find_by(person_id: @other.id, agreement_tag: "motorpool-policy", year: 2026)
    assert_includes output, "motorpool-policy: 1 rows written, 1 without log, 1 logged with flag off"
  end

  test "resolves agreement_version before document existed, between edits, and after last edit" do
    t_before = Time.zone.local(2023, 5, 1, 10, 0, 0)
    t_create = Time.zone.local(2024, 1, 10, 12, 0, 0)
    t_between = Time.zone.local(2024, 6, 15, 12, 0, 0)
    t_edit = Time.zone.local(2025, 2, 20, 14, 0, 0)
    t_doc_updated = Time.zone.local(2025, 2, 20, 14, 0, 3)
    t_after = Time.zone.local(2026, 3, 1, 16, 0, 0)

    document = create_agreement_document("motorpool-policy", created_at: t_create, updated_at: t_doc_updated)
    log_row("document-create", person_id: @admin.id, created_at: t_create,
            data: { id: document.id, body: "<p>v1</p>" })
    log_row("document-update", person_id: @admin.id, created_at: t_edit,
            data: { id: document.id.to_s, body: ["<p>v1</p>", "<p>v2</p>"], updated_at: [t_create.to_s, t_doc_updated.to_s] })

    flag_event(@ranger, 2023, signed_motorpool_agreement: true)
    flag_event(@ranger, 2024, signed_motorpool_agreement: true)
    flag_event(@ranger, 2026, signed_motorpool_agreement: true)

    log_row("agreement-signature", person_id: @ranger.id, target_person_id: nil, created_at: t_before,
            data: { tag: "motorpool-policy", signature: true })
    log_row("agreement-signature", person_id: @ranger.id, target_person_id: nil, created_at: t_between,
            data: { tag: "motorpool-policy", signature: true })
    log_row("agreement-signature", person_id: @ranger.id, target_person_id: nil, created_at: t_after,
            data: { tag: "motorpool-policy", signature: true })

    convert

    assert_agreement(@ranger, "motorpool-policy", 2023,
                     signed_at: t_before, signed_by_id: @ranger.id, agreement_version: nil)
    assert_agreement(@ranger, "motorpool-policy", 2024,
                     signed_at: t_between, signed_by_id: @ranger.id, agreement_version: t_create)
    assert_agreement(@ranger, "motorpool-policy", 2026,
                     signed_at: t_after, signed_by_id: @ranger.id, agreement_version: t_doc_updated)
  end

  test "skips deleted people and keeps deleted signer ids on existing people" do
    deleted_id = Person.maximum(:id).to_i + 99_999
    t_signed = Time.zone.local(2026, 6, 1, 12, 0, 0)

    log_row("person-update", person_id: deleted_id, target_person_id: deleted_id, created_at: t_signed,
            data: { behavioral_agreement: [false, true] })
    log_row("agreement-signature", person_id: deleted_id, target_person_id: nil, created_at: t_signed,
            data: { tag: "motorpool-policy", signature: true })

    flag_event(@ranger, 2026, signed_nda: true)
    log_row("agreement-signature", person_id: deleted_id, target_person_id: @ranger.id, created_at: t_signed,
            data: { tag: "dept-nda", signature: true })

    output = capture_io { MIGRATION.new.send(:convert_agreements) }.first

    assert_nil PersonAgreement.find_by(person_id: deleted_id)
    assert_agreement(@ranger, "dept-nda", 2026, signed_at: t_signed, signed_by_id: deleted_id)
    assert_includes output, "motorpool-policy: 0 rows written, 0 without log, 0 logged with flag off"
  end

  test "ignores malformed log data without failing" do
    t_valid = Time.zone.local(2026, 7, 1, 12, 0, 0)

    insert_raw_log("person-update", data: nil)
    insert_raw_log("person-update", data: "not json {behavioral_agreement")
    insert_raw_log("person-update", data: '["behavioral_agreement"]')
    insert_raw_log("person-event-update", data: '{"signed_motorpool_agreement":"maybe","person_id:year":"bad"}')
    insert_raw_log("agreement-signature", data: "123")
    insert_raw_log("agreement-signature", data: '{"tag":42,"signature":true}')
    insert_raw_log("document-update", data: "{broken")

    flag_behavioral(@ranger)
    log_row("person-update", person_id: @ranger.id, target_person_id: @ranger.id, created_at: t_valid,
            data: { behavioral_agreement: [0, 1] })

    convert

    assert_agreement(@ranger, "behavioral-standards", 0, signed_at: t_valid, signed_by_id: @ranger.id)
  end

  test "running the conversion a second time changes nothing" do
    t_signed = Time.zone.local(2026, 6, 1, 12, 0, 0)
    flag_behavioral(@ranger)
    flag_event(@ranger, 2026, signed_motorpool_agreement: true)
    log_row("person-update", person_id: @ranger.id, target_person_id: @ranger.id, created_at: t_signed,
            data: { behavioral_agreement: [false, true] })
    log_row("agreement-signature", person_id: @ranger.id, target_person_id: nil, created_at: t_signed,
            data: { tag: "motorpool-policy", signature: true })

    convert
    snapshot = PersonAgreement.order(:id).pluck(:id, :person_id, :agreement_tag, :year, :signed_at, :signed_by_id,
                                                :agreement_version)

    output = capture_io { MIGRATION.new.send(:convert_agreements) }.first

    assert_equal snapshot,
                 PersonAgreement.order(:id).pluck(:id, :person_id, :agreement_tag, :year, :signed_at, :signed_by_id,
                                                  :agreement_version)
    assert_includes output, "behavioral-standards: 0 rows written"
    assert_includes output, "motorpool-policy: 0 rows written"
  end

  test "down copies rows back into flags, creates missing person_event rows, clears removed flags, and leaves updated_at" do
    old_updated_at = Time.zone.local(2021, 1, 15, 8, 30, 0)
    MIGRATION::MigrationPerson.where(id: @ranger.id).update_all(behavioral_agreement: false, updated_at: old_updated_at)
    MIGRATION::MigrationPerson.where(id: @other.id).update_all(behavioral_agreement: true, updated_at: old_updated_at)

    # @ranger has behavioral-standards now; @other's was removed.
    PersonAgreement.create!(person: @ranger, agreement_tag: "behavioral-standards", year: 0)

    # @ranger has an existing person_event row where radio was cleared and motorpool + nda were added.
    flag_event(@ranger, 2026, asset_authorized: true, org_vehicle_insurance: true)
    PersonAgreement.create!(person: @ranger, agreement_tag: "motorpool-policy", year: 2026)
    PersonAgreement.create!(person: @ranger, agreement_tag: "dept-nda", year: 2026)

    # @other has no person_event row yet for 2027, with personal vehicle + sandman + radio agreements.
    PersonAgreement.create!(person: @other, agreement_tag: "personal-vehicle-agreement", year: 2027)
    PersonAgreement.create!(person: @other, agreement_tag: "sandman-affidavit", year: 2027)
    PersonAgreement.create!(person: @other, agreement_tag: "radio-checkout-agreement", year: 2027)

    restore

    ranger_row = MIGRATION::MigrationPerson.find(@ranger.id)
    other_row = MIGRATION::MigrationPerson.find(@other.id)
    assert ranger_row.behavioral_agreement
    assert_equal old_updated_at, ranger_row.updated_at
    assert_not other_row.behavioral_agreement
    assert_equal old_updated_at, other_row.updated_at

    ranger_event = MIGRATION::MigrationPersonEvent.find_by(person_id: @ranger.id, year: 2026)
    assert ranger_event.signed_motorpool_agreement
    assert ranger_event.signed_nda
    assert_not ranger_event.asset_authorized
    assert ranger_event.org_vehicle_insurance

    other_event = MIGRATION::MigrationPersonEvent.find_by(person_id: @other.id, year: 2027)
    assert_not_nil other_event
    assert other_event.signed_personal_vehicle_agreement
    assert other_event.sandman_affidavit
    assert other_event.asset_authorized
    assert_not other_event.signed_motorpool_agreement
    assert_not other_event.signed_nda
  end

  private

  def convert = ActiveRecord::Migration.suppress_messages { MIGRATION.new.send(:convert_agreements) }

  def restore = ActiveRecord::Migration.suppress_messages { MIGRATION.new.send(:restore_flags) }

  def flag_behavioral(person)
    MIGRATION::MigrationPerson.where(id: person.id).update_all(behavioral_agreement: true)
  end

  def flag_event(person, year, **flags)
    MIGRATION::MigrationPersonEvent.insert_all([{ person_id: person.id, year: }])
    MIGRATION::MigrationPersonEvent.where(person_id: person.id, year:).update_all(flags) if flags.any?
  end

  def log_row(event, person_id:, created_at:, data:, target_person_id: nil)
    MIGRATION::MigrationActionLog.create!(
      event:,
      person_id:,
      target_person_id:,
      message: "",
      data: data.to_json,
      created_at:
    )
  end

  def insert_raw_log(event, data:)
    MIGRATION::MigrationActionLog.create!(
      event:,
      person_id: @ranger.id,
      target_person_id: @ranger.id,
      message: "",
      data:,
      created_at: Time.zone.local(2026, 6, 1, 12, 0, 0)
    )
  end

  def create_agreement_document(tag, created_at:, updated_at:)
    MIGRATION::MigrationDocument.create!(
      association_type: "agreement",
      association_key: tag,
      description: tag,
      body: "<p>Agreement</p>",
      person_create_id: @admin.id,
      person_update_id: @admin.id,
      created_at:,
      updated_at:
    )
  end

  def assert_agreement(person, tag, year, signed_at:, signed_by_id:, agreement_version: :skip)
    row = PersonAgreement.find_by(person_id: person.id, agreement_tag: tag, year:)
    assert_not_nil row, "expected person_agreement for #{person.id}, #{tag}, #{year}"
    if signed_at.nil?
      assert_nil row.signed_at
    else
      assert_equal signed_at, row.signed_at
    end
    if signed_by_id.nil?
      assert_nil row.signed_by_id
    else
      assert_equal signed_by_id, row.signed_by_id
    end
    return if agreement_version == :skip

    if agreement_version.nil?
      assert_nil row.agreement_version
    else
      assert_equal agreement_version, row.agreement_version
    end
  end
end
