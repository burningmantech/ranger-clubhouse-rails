# frozen_string_literal: true

require "test_helper"

class PersonAuthorizationTest < ActiveSupport::TestCase
  include PersonTestFactory

  setup do
    PersonAuthorization.delete_all
    ActionLog.delete_all
    Current.reset
    @ranger = person(:active_ranger)
    @other = person(:echelon_ranger)
    @admin = person(:inactive_ranger)
  end

  teardown { Current.reset }

  test "valid with required attributes, default entity_id, and nullable metadata" do
    authorization = PersonAuthorization.new(
      person: @ranger,
      year: 2026,
      authorization_type: PersonAuthorization::MVR_ELIGIBLE,
      authorized_thru: PersonAuthorization::MANUAL
    )

    assert_predicate authorization, :valid?
    assert_equal PersonAuthorization::NO_ENTITY, authorization.entity_id
    assert authorization.save!
    assert_nil authorization.authorized_at
    assert_nil authorization.authorized_by_id
  end

  test "allows every documented type and source pair and rejects every other combination" do
    all_sources = [
      PersonAuthorization::MANUAL,
      PersonAuthorization::AUTOMATIC,
      PersonAuthorization::THRU_SIGNUP,
      PersonAuthorization::THRU_POSITION,
      PersonAuthorization::THRU_TEAM
    ]

    assert_predicate PersonAuthorization::ALLOWED_SOURCES, :frozen?
    assert_equal(
      {
        PersonAuthorization::MVR_ELIGIBLE => [
          PersonAuthorization::MANUAL,
          PersonAuthorization::THRU_SIGNUP,
          PersonAuthorization::THRU_POSITION,
          PersonAuthorization::THRU_TEAM
        ],
        PersonAuthorization::PERSONAL_VEHICLE => [
          PersonAuthorization::MANUAL,
          PersonAuthorization::THRU_POSITION,
          PersonAuthorization::THRU_TEAM
        ],
        PersonAuthorization::ORG_VEHICLE_INSURANCE => [
          PersonAuthorization::MANUAL,
          PersonAuthorization::AUTOMATIC
        ]
      },
      PersonAuthorization::ALLOWED_SOURCES
    )

    PersonAuthorization::ALLOWED_SOURCES.each do |type, allowed|
      all_sources.each do |source|
        record = PersonAuthorization.new(
          person: @ranger,
          year: 2026,
          authorization_type: type,
          authorized_thru: source
        )
        if allowed.include?(source)
          assert_predicate record, :valid?, "expected #{type} + #{source} to be valid"
        else
          assert_not record.valid?, "expected #{type} + #{source} to be invalid"
          assert_predicate record.errors[:authorized_thru], :any?
        end
      end
    end
  end

  test "validates person, type, source, year, and entity_id" do
    missing_person = PersonAuthorization.new(
      year: 2026,
      authorization_type: PersonAuthorization::PERSONAL_VEHICLE,
      authorized_thru: PersonAuthorization::MANUAL
    )
    assert_not missing_person.valid?
    assert_predicate missing_person.errors[:person], :any?

    unknown_type = PersonAuthorization.new(
      person: @ranger,
      year: 2026,
      authorization_type: "unknown-type",
      authorized_thru: PersonAuthorization::MANUAL
    )
    assert_not unknown_type.valid?
    assert_predicate unknown_type.errors[:authorization_type], :any?

    blank_source = PersonAuthorization.new(
      person: @ranger,
      year: 2026,
      authorization_type: PersonAuthorization::PERSONAL_VEHICLE,
      authorized_thru: ""
    )
    assert_not blank_source.valid?
    assert_predicate blank_source.errors[:authorized_thru], :any?

    [nil, 0, -1, 2026.5, "abc"].each do |bad_year|
      record = PersonAuthorization.new(
        person: @ranger,
        year: bad_year,
        authorization_type: PersonAuthorization::PERSONAL_VEHICLE,
        authorized_thru: PersonAuthorization::MANUAL
      )
      assert_not record.valid?, "expected year #{bad_year.inspect} to be invalid"
      assert_predicate record.errors[:year], :any?
    end

    negative_entity = PersonAuthorization.new(
      person: @ranger,
      year: 2026,
      authorization_type: PersonAuthorization::MVR_ELIGIBLE,
      authorized_thru: PersonAuthorization::THRU_TEAM,
      entity_id: -1
    )
    assert_not negative_entity.valid?
    assert_predicate negative_entity.errors[:entity_id], :any?
  end

  test "unique index rejects duplicates and allows distinct sources, entities, years, and people" do
    PersonAuthorization.create!(
      person: @ranger,
      year: 2026,
      authorization_type: PersonAuthorization::MVR_ELIGIBLE,
      authorized_thru: PersonAuthorization::MANUAL
    )

    assert_raises(ActiveRecord::RecordNotUnique) do
      PersonAuthorization.create!(
        person: @ranger,
        year: 2026,
        authorization_type: PersonAuthorization::MVR_ELIGIBLE,
        authorized_thru: PersonAuthorization::MANUAL
      )
    end

    # Same person, year, type with different sources and entities are distinct rows.
    assert PersonAuthorization.create!(
      person: @ranger,
      year: 2026,
      authorization_type: PersonAuthorization::MVR_ELIGIBLE,
      authorized_thru: PersonAuthorization::THRU_TEAM,
      entity_id: 10
    )
    assert PersonAuthorization.create!(
      person: @ranger,
      year: 2026,
      authorization_type: PersonAuthorization::MVR_ELIGIBLE,
      authorized_thru: PersonAuthorization::THRU_TEAM,
      entity_id: 11
    )
    assert PersonAuthorization.create!(
      person: @ranger,
      year: 2027,
      authorization_type: PersonAuthorization::MVR_ELIGIBLE,
      authorized_thru: PersonAuthorization::MANUAL
    )
    assert PersonAuthorization.create!(
      person: @other,
      year: 2026,
      authorization_type: PersonAuthorization::MVR_ELIGIBLE,
      authorized_thru: PersonAuthorization::MANUAL
    )
  end

  test "writes action logs on create and destroy" do
    Current.person = @admin
    authorization = nil

    assert_difference -> { ActionLog.where(event: "person-authorization-create").count }, 1 do
      authorization = PersonAuthorization.create!(
        person: @ranger,
        year: 2026,
        authorization_type: PersonAuthorization::ORG_VEHICLE_INSURANCE,
        authorized_thru: PersonAuthorization::MANUAL,
        authorized_by: @admin,
        authorized_at: Time.zone.local(2026, 6, 1, 12, 0, 0)
      )
    end

    create_log = ActionLog.where(event: "person-authorization-create").last
    assert_equal @admin.id, create_log.person_id
    assert_equal @ranger.id, create_log.target_person_id
    assert_equal PersonAuthorization::ORG_VEHICLE_INSURANCE, create_log.data["authorization_type"]

    assert_difference -> { ActionLog.where(event: "person-authorization-delete").count }, 1 do
      authorization.destroy!
    end

    delete_log = ActionLog.where(event: "person-authorization-delete").last
    assert_equal @admin.id, delete_log.person_id
    assert_equal @ranger.id, delete_log.target_person_id
    assert_equal authorization.id, delete_log.data["id"]
  end

  test "deleting a person deletes their authorizations but keeps rows they authorized for others" do
    leaver = create_person("AuthLeaver")
    own = PersonAuthorization.create!(
      person: leaver,
      year: 2026,
      authorization_type: PersonAuthorization::PERSONAL_VEHICLE,
      authorized_thru: PersonAuthorization::MANUAL
    )
    granted = PersonAuthorization.create!(
      person: @ranger,
      year: 2026,
      authorization_type: PersonAuthorization::ORG_VEHICLE_INSURANCE,
      authorized_thru: PersonAuthorization::MANUAL,
      authorized_by: leaver
    )

    leaver.destroy!

    assert_not PersonAuthorization.exists?(own.id)
    assert PersonAuthorization.exists?(granted.id)
    assert_equal leaver.id, granted.reload.authorized_by_id
    assert_nil granted.authorized_by
  end

  test "types_for returns distinct authorization types for a person and year in one query" do
    PersonAuthorization.create!(
      person: @ranger,
      year: 2026,
      authorization_type: PersonAuthorization::MVR_ELIGIBLE,
      authorized_thru: PersonAuthorization::THRU_TEAM,
      entity_id: 1
    )
    PersonAuthorization.create!(
      person: @ranger,
      year: 2026,
      authorization_type: PersonAuthorization::MVR_ELIGIBLE,
      authorized_thru: PersonAuthorization::THRU_POSITION,
      entity_id: 2
    )
    PersonAuthorization.create!(
      person: @ranger,
      year: 2026,
      authorization_type: PersonAuthorization::ORG_VEHICLE_INSURANCE,
      authorized_thru: PersonAuthorization::MANUAL
    )
    PersonAuthorization.create!(
      person: @ranger,
      year: 2025,
      authorization_type: PersonAuthorization::PERSONAL_VEHICLE,
      authorized_thru: PersonAuthorization::MANUAL
    )
    PersonAuthorization.create!(
      person: @other,
      year: 2026,
      authorization_type: PersonAuthorization::PERSONAL_VEHICLE,
      authorized_thru: PersonAuthorization::MANUAL
    )

    types = nil
    assert_queries_count(1) do
      types = PersonAuthorization.types_for(@ranger.id, 2026)
    end

    assert_equal Set[PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::ORG_VEHICLE_INSURANCE], types
    assert_equal Set[PersonAuthorization::PERSONAL_VEHICLE], PersonAuthorization.types_for(@ranger.id, 2025)
    assert_equal Set.new, PersonAuthorization.types_for(@admin.id, 2026)
  end

  test "person_ids_with filters by type, year, and person_ids, returning empty set with no query when blank" do
    PersonAuthorization.create!(
      person: @ranger,
      year: 2026,
      authorization_type: PersonAuthorization::MVR_ELIGIBLE,
      authorized_thru: PersonAuthorization::THRU_TEAM,
      entity_id: 1
    )
    PersonAuthorization.create!(
      person: @ranger,
      year: 2026,
      authorization_type: PersonAuthorization::MVR_ELIGIBLE,
      authorized_thru: PersonAuthorization::THRU_TEAM,
      entity_id: 2
    )
    PersonAuthorization.create!(
      person: @other,
      year: 2026,
      authorization_type: PersonAuthorization::MVR_ELIGIBLE,
      authorized_thru: PersonAuthorization::MANUAL
    )
    PersonAuthorization.create!(
      person: @admin,
      year: 2025,
      authorization_type: PersonAuthorization::MVR_ELIGIBLE,
      authorized_thru: PersonAuthorization::MANUAL
    )
    PersonAuthorization.create!(
      person: @admin,
      year: 2026,
      authorization_type: PersonAuthorization::PERSONAL_VEHICLE,
      authorized_thru: PersonAuthorization::MANUAL
    )

    assert_equal Set[@ranger.id],
                 PersonAuthorization.person_ids_with(
                   PersonAuthorization::MVR_ELIGIBLE, 2026, [@ranger.id, @admin.id]
                 )
    assert_equal Set[@ranger.id, @other.id],
                 PersonAuthorization.person_ids_with(
                   PersonAuthorization::MVR_ELIGIBLE, 2026, [@ranger.id, @other.id, @admin.id]
                 )

    assert_queries_count(0) do
      assert_equal Set.new, PersonAuthorization.person_ids_with(PersonAuthorization::MVR_ELIGIBLE, 2026, [])
      assert_equal Set.new, PersonAuthorization.person_ids_with(PersonAuthorization::MVR_ELIGIBLE, 2026, nil)
    end
  end
end
