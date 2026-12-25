# frozen_string_literal: true

require "test_helper"

class AgreementsTest < ActiveSupport::TestCase
  include ActiveSupport::Testing::TimeHelpers
  include AgreementTestHelper
  include AuthorizationTestHelper
  include TimesheetAdminTestHelper

  setup do
    travel_to Time.zone.local(2026, 4, 16, 12, 0, 0)

    @person = person(:active_ranger)
    @admin = person(:auditor_ranger)
    # admin_set_signature stamps Current.person on its audit row, so the acting
    # administrator has to be set for the whole of this case.
    Current.person = @admin
    @year = Current.year

    PersonEvent.where(person_id: @person.id).delete_all
    PersonAgreement.where(person_id: @person.id).delete_all

    Agreements::DOCUMENTS.each_key do |tag|
      Document.create!(association_type: Document::TYPE_AGREEMENT, association_key: tag,
                       description: tag.titleize, body: "Body",
                       person_create_id: @admin.id, person_update_id: @admin.id)
    end
  end

  teardown do
    Current.reset
    travel_back
  end

  test "retrieve hides invisible documents by default" do
    tags = Agreements.retrieve(@person).map(&:tag)

    assert_not_includes tags, Document::SANDMAN_AFFIDAVIT_TAG
    assert_includes tags, Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG
  end

  test "retrieve include_hidden returns invisible documents flagged not visible" do
    agreements = Agreements.retrieve(@person, include_hidden: true)

    assert_equal Agreements::DOCUMENTS.size, agreements.size
    sandman = agreements.find { |a| a.tag == Document::SANDMAN_AFFIDAVIT_TAG }
    assert_not sandman.visible
    behavioral = agreements.find { |a| a.tag == Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG }
    assert behavioral.visible
    assert_equal Agreements::TERM_LIFETIME, behavioral.term
    assert_nil behavioral.signature
    assert_equal false, behavioral.signed
  end

  test "retrieve lists the Department NDA only for a raw Event Management holder" do
    assert_not_includes Agreements.retrieve(@person).map(&:tag), Document::DEPT_NDA_TAG

    ensure_role(Role::EVENT_MANAGEMENT, "Event Management")
    grant_role(@person, Role::EVENT_MANAGEMENT)

    # Person memoizes its RoleManager, so the grant is only seen by a fresh instance.
    assert_includes Agreements.retrieve(Person.find(@person.id)).map(&:tag), Document::DEPT_NDA_TAG
  end

  test "retrieve reads annual signatures for the requested year and includes preloaded signature rows" do
    past = @year - 1
    row = record_agreement(@person, Document::MOTORPOOL_POLICY_TAG, year: past,
                           signed_at: Time.zone.local(past, 6, 1, 10, 0, 0),
                           signed_by_id: @admin.id)

    find = ->(list) { list.find { |a| a.tag == Document::MOTORPOOL_POLICY_TAG } }

    past_item = find.call(Agreements.retrieve(@person, year: past, include_hidden: true))
    assert_equal true, past_item.signed
    assert_equal row.id, past_item.signature.id
    assert past_item.signature.association(:signed_by).loaded?
    assert_equal @admin.id, past_item.signature.signed_by.id

    current_item = find.call(Agreements.retrieve(@person, include_hidden: true))
    assert_equal false, current_item.signed
    assert_nil current_item.signature
  end

  test "sign_agreement writes the row with metadata and a self-signed action log" do
    document = Document.find_agreement(Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG)

    assert_difference -> { ActionLog.where(event: "agreement-signature").count }, 1 do
      Agreements.sign_agreement(@person, Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG)
    end

    row = PersonAgreement.find_by!(person_id: @person.id, agreement_tag: Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG,
                                   year: PersonAgreement::LIFETIME_YEAR)
    assert_equal Current.time, row.signed_at
    assert_equal @person.id, row.signed_by_id
    assert_equal document.updated_at, row.agreement_version

    log = ActionLog.where(event: "agreement-signature").order(:id).last
    assert_equal @person.id, log.person_id
    assert_nil log.target_person_id
    assert_equal({ "tag" => Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG, "signature" => true }, log.data)
  end

  test "sign_agreement a second time leaves the first row alone and writes no second log" do
    Agreements.sign_agreement(@person, Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG)
    first_row = PersonAgreement.find_by!(person_id: @person.id,
                                         agreement_tag: Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG,
                                         year: PersonAgreement::LIFETIME_YEAR)

    travel_to Time.zone.local(2026, 4, 17, 12, 0, 0)

    assert_no_difference -> { ActionLog.where(event: "agreement-signature").count } do
      Agreements.sign_agreement(@person, Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG)
    end

    assert_equal first_row.signed_at, first_row.reload.signed_at
  end

  test "sign_agreement refuses an unavailable document" do
    Setting.find_or_initialize_by(name: Setting::MOTOR_POOL_PROTOCOL_ENABLED).update!(value: "false")

    assert_raises(ArgumentError) do
      Agreements.sign_agreement(@person, Document::MOTORPOOL_POLICY_TAG)
    end
    assert_not Agreements.did_sign_document?(@person, Document::MOTORPOOL_POLICY_TAG)
  end

  test "sign_agreement records the checked document's updated_at even if the document changes afterwards" do
    document = Document.find_agreement(Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG)
    checked_at = document.updated_at
    Document.where(id: document.id).update_all(updated_at: checked_at + 1.hour)

    Agreements.sign_agreement(@person, Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG, document:)

    row = PersonAgreement.find_by!(person_id: @person.id,
                                   agreement_tag: Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG,
                                   year: PersonAgreement::LIFETIME_YEAR)
    assert_equal checked_at, row.agreement_version
  end

  test "sign_agreement records a null agreement_version when no document exists" do
    Document.find_agreement(Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG).destroy!

    Agreements.sign_agreement(@person, Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG)

    row = PersonAgreement.find_by!(person_id: @person.id,
                                   agreement_tag: Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG,
                                   year: PersonAgreement::LIFETIME_YEAR)
    assert_nil row.agreement_version
  end

  test "admin_set_signature sets and clears a lifetime signature with admin as signer" do
    assert_difference -> { ActionLog.where(event: "agreement-signature", target_person_id: @person.id).count }, 1 do
      Agreements.admin_set_signature(@person, Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG, true)
    end

    row = PersonAgreement.find_by!(person_id: @person.id,
                                   agreement_tag: Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG,
                                   year: PersonAgreement::LIFETIME_YEAR)
    assert_equal @admin.id, row.signed_by_id
    assert_equal Current.time, row.signed_at

    log = ActionLog.where(event: "agreement-signature", target_person_id: @person.id).order(:id).last
    assert_equal @admin.id, log.person_id
    assert_equal({ "tag" => Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG, "signature" => true }, log.data)

    assert_difference -> { ActionLog.where(event: "agreement-signature", target_person_id: @person.id).count }, 1 do
      Agreements.admin_set_signature(@person, Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG, false)
    end

    assert_not Agreements.did_sign_document?(@person, Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG)
    clear_log = ActionLog.where(event: "agreement-signature", target_person_id: @person.id).order(:id).last
    assert_equal({ "tag" => Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG, "signature" => false }, clear_log.data)
  end

  test "admin_set_signature sets an annual signature for the current year and works with a projected Person" do
    projected = Person.select(:id, :callsign, :status, :email).find(@person.id)

    Agreements.admin_set_signature(projected, Document::MOTORPOOL_POLICY_TAG, true)

    assert Agreements.did_sign_document?(@person, Document::MOTORPOOL_POLICY_TAG, year: @year)
    assert_not Agreements.did_sign_document?(@person, Document::MOTORPOOL_POLICY_TAG, year: @year - 1)
  end

  test "admin_set_signature is a no-op both when already signed and when already unsigned" do
    assert_no_difference -> { ActionLog.where(event: "agreement-signature").count } do
      Agreements.admin_set_signature(@person, Document::MOTORPOOL_POLICY_TAG, false)
    end

    Agreements.admin_set_signature(@person, Document::MOTORPOOL_POLICY_TAG, true)

    assert_no_difference -> { ActionLog.where(event: "agreement-signature").count } do
      Agreements.admin_set_signature(@person, Document::MOTORPOOL_POLICY_TAG, true)
    end
  end

  test "writer survives a concurrent RecordNotUnique without logging a second row" do
    first_signed_at = Time.zone.local(2026, 4, 15, 9, 0, 0)
    PersonAgreement.create!(
      person: @person,
      agreement_tag: Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG,
      year: PersonAgreement::LIFETIME_YEAR,
      signed_at: first_signed_at,
      signed_by_id: @person.id
    )

    # Simulate the race where find_by saw nothing before another request committed.
    original = PersonAgreement.method(:find_by)
    raced = false
    PersonAgreement.define_singleton_method(:find_by) do |*args, **kwargs|
      unless raced
        raced = true
        return nil
      end
      original.call(*args, **kwargs)
    end

    begin
      assert_no_difference -> { ActionLog.where(event: "agreement-signature").count } do
        Agreements.sign_agreement(@person, Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG)
      end
    ensure
      PersonAgreement.define_singleton_method(:find_by, original)
    end

    row = PersonAgreement.find_by!(person_id: @person.id,
                                   agreement_tag: Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG,
                                   year: PersonAgreement::LIFETIME_YEAR)
    assert_equal first_signed_at, row.signed_at
  end

  test "admin_set_signature raises for an unknown tag" do
    assert_raises(ActiveRecord::RecordNotFound) do
      Agreements.admin_set_signature(@person, "no-such-agreement", true)
    end
  end

  test "did_sign_document? raises for an unknown tag" do
    assert_raises(ActiveRecord::RecordNotFound) do
      Agreements.did_sign_document?(@person, "no-such-agreement")
    end
  end

  test "personal vehicle agreement is visible only when both personal-vehicle and org-vehicle-insurance are held" do
    PersonAuthorization.where(person_id: @person.id).delete_all
    visible = -> { Agreements.retrieve(@person, year: @year).map(&:tag) }

    assert_not_includes visible.call, Document::PERSONAL_VEHICLE_AGREEMENT_TAG

    record_authorization(@person, PersonAuthorization::PERSONAL_VEHICLE, year: @year)
    assert_not_includes visible.call, Document::PERSONAL_VEHICLE_AGREEMENT_TAG

    record_authorization(@person, PersonAuthorization::ORG_VEHICLE_INSURANCE, year: @year)
    assert_includes visible.call, Document::PERSONAL_VEHICLE_AGREEMENT_TAG
    assert_not_includes Agreements.retrieve(@person, year: @year - 1).map(&:tag),
                        Document::PERSONAL_VEHICLE_AGREEMENT_TAG
  end
end
