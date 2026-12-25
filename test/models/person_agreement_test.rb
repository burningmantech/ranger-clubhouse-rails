# frozen_string_literal: true

require "test_helper"

class PersonAgreementTest < ActiveSupport::TestCase
  include CacheTestHelper
  include PersonTestFactory

  setup do
    PersonAgreement.delete_all
    @ranger = person(:active_ranger)
    @other = person(:echelon_ranger)
    @admin = person(:inactive_ranger)
  end

  test "valid with required attributes and nullable metadata" do
    agreement = PersonAgreement.new(
      person: @ranger,
      agreement_tag: Document::MOTORPOOL_POLICY_TAG,
      year: 2026
    )

    assert_predicate agreement, :valid?
    assert agreement.save!
    assert_nil agreement.signed_at
    assert_nil agreement.signed_by_id
    assert_nil agreement.agreement_version
  end

  test "accepts lifetime year 0" do
    agreement = PersonAgreement.new(
      person: @ranger,
      agreement_tag: Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG,
      year: PersonAgreement::LIFETIME_YEAR
    )

    assert_predicate agreement, :valid?
  end

  test "validates required columns and unique index rejects duplicate person, tag and year" do
    missing_person = PersonAgreement.new(agreement_tag: Document::DEPT_NDA_TAG, year: 2026)
    assert_not missing_person.valid?
    assert_predicate missing_person.errors[:person], :any?

    missing_tag = PersonAgreement.new(person: @ranger, agreement_tag: "", year: 2026)
    assert_not missing_tag.valid?
    assert_predicate missing_tag.errors[:agreement_tag], :any?

    missing_year = PersonAgreement.new(person: @ranger, agreement_tag: Document::DEPT_NDA_TAG, year: nil)
    assert_not missing_year.valid?
    assert_predicate missing_year.errors[:year], :any?

    negative_year = PersonAgreement.new(person: @ranger, agreement_tag: Document::DEPT_NDA_TAG, year: -1)
    assert_not negative_year.valid?
    assert_predicate negative_year.errors[:year], :any?

    PersonAgreement.create!(person: @ranger, agreement_tag: Document::DEPT_NDA_TAG, year: 2026)

    assert_raises(ActiveRecord::RecordNotUnique) do
      PersonAgreement.create!(person: @ranger, agreement_tag: Document::DEPT_NDA_TAG, year: 2026)
    end

    next_year = PersonAgreement.new(person: @ranger, agreement_tag: Document::DEPT_NDA_TAG, year: 2027)
    assert_predicate next_year, :valid?

    other_person = PersonAgreement.new(person: @other, agreement_tag: Document::DEPT_NDA_TAG, year: 2026)
    assert_predicate other_person, :valid?
  end

  test "purges role cache after commit only for the Department NDA" do
    with_cache_store do |cache|
      key = RoleManager.cache_key(@ranger.id)
      cache.write(key, [[Role::EVENT_MANAGEMENT], [], []])

      PersonAgreement.create!(person: @ranger, agreement_tag: Document::MOTORPOOL_POLICY_TAG, year: Current.year)
      assert cache.exist?(key), "non-NDA agreements must not purge the role cache"

      nda = PersonAgreement.create!(person: @ranger, agreement_tag: Document::DEPT_NDA_TAG, year: Current.year)
      assert_not cache.exist?(key), "creating the NDA must purge the role cache"

      cache.write(key, [[Role::EVENT_MANAGEMENT], [], []])
      nda.destroy!
      assert_not cache.exist?(key), "destroying the NDA must purge the role cache"
    end
  end

  test "does not write action logs when created or destroyed" do
    ActionLog.delete_all

    assert_no_difference -> { ActionLog.count } do
      agreement = PersonAgreement.create!(
        person: @ranger,
        agreement_tag: Document::MOTORPOOL_POLICY_TAG,
        year: 2026,
        signed_at: Time.zone.local(2026, 6, 1, 12, 0, 0),
        signed_by: @admin
      )
      agreement.destroy!
    end
  end

  test "deleting a person deletes their agreements but keeps rows they recorded for others" do
    leaver = create_person("AgreementLeaver")
    own = PersonAgreement.create!(person: leaver, agreement_tag: Document::MOTORPOOL_POLICY_TAG, year: 2026)
    recorded = PersonAgreement.create!(
      person: @ranger,
      agreement_tag: Document::SANDMAN_AFFIDAVIT_TAG,
      year: 2026,
      signed_by: leaver
    )

    leaver.destroy!

    assert_not PersonAgreement.exists?(own.id)
    assert PersonAgreement.exists?(recorded.id)
    assert_equal leaver.id, recorded.reload.signed_by_id
    assert_nil recorded.signed_by
  end

  test "signed_tags returns lifetime and year tags in one query" do
    PersonAgreement.create!(
      person: @ranger,
      agreement_tag: Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG,
      year: PersonAgreement::LIFETIME_YEAR
    )
    PersonAgreement.create!(person: @ranger, agreement_tag: Document::MOTORPOOL_POLICY_TAG, year: 2026)
    PersonAgreement.create!(person: @ranger, agreement_tag: Document::SANDMAN_AFFIDAVIT_TAG, year: 2025)
    PersonAgreement.create!(person: @other, agreement_tag: Document::DEPT_NDA_TAG, year: 2026)

    tags = nil
    assert_queries_count(1) do
      tags = PersonAgreement.signed_tags(@ranger.id, 2026)
    end

    assert_equal Set[Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG, Document::MOTORPOOL_POLICY_TAG], tags
    assert_equal Set[Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG],
                 PersonAgreement.signed_tags(@ranger.id, PersonAgreement::LIFETIME_YEAR)
    assert_empty PersonAgreement.signed_tags(@admin.id, 2026)
  end

  test "signed_person_ids filters by tag, year and given person ids" do
    PersonAgreement.create!(person: @ranger, agreement_tag: Document::MOTORPOOL_POLICY_TAG, year: 2026)
    PersonAgreement.create!(person: @other, agreement_tag: Document::MOTORPOOL_POLICY_TAG, year: 2026)
    PersonAgreement.create!(person: @admin, agreement_tag: Document::MOTORPOOL_POLICY_TAG, year: 2025)
    PersonAgreement.create!(person: @admin, agreement_tag: Document::DEPT_NDA_TAG, year: 2026)
    PersonAgreement.create!(
      person: @ranger,
      agreement_tag: Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG,
      year: PersonAgreement::LIFETIME_YEAR
    )

    assert_equal Set[@ranger.id],
                 PersonAgreement.signed_person_ids(Document::MOTORPOOL_POLICY_TAG, 2026, [@ranger.id, @admin.id])
    assert_equal Set[@ranger.id],
                 PersonAgreement.signed_person_ids(
                   Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG,
                   PersonAgreement::LIFETIME_YEAR,
                   [@ranger.id, @other.id]
                 )

    assert_queries_count(0) do
      assert_empty PersonAgreement.signed_person_ids(Document::MOTORPOOL_POLICY_TAG, 2026, [])
      assert_empty PersonAgreement.signed_person_ids(Document::MOTORPOOL_POLICY_TAG, 2026, nil)
    end
  end
end
