# frozen_string_literal: true

require "test_helper"
require Rails.root.join("db/migrate/20261218224500_create_prospective_questionnaire")

class ProspectiveQuestionnaireTest < ActiveSupport::TestCase
  setup do
    Current.reset
    @active = prospective_questionnaire(:active_default)
    @draft = prospective_questionnaire(:inactive_draft)
    @vc = person(:echelon_ranger)
    Current.person = @vc
  end

  teardown do
    Current.reset
  end

  test "migration seed constants hold all five fixed questions and {{year}} placeholder" do
    content = CreateProspectiveQuestionnaire::INITIAL_CONTENT

    assert_equal ProspectiveQuestionnaire::QUESTION_KEYS, content.keys
    ProspectiveQuestionnaire::QUESTION_KEYS.each do |key|
      assert_predicate content[key]["prompt"], :present?, "missing seeded prompt for #{key}"
      assert_predicate content[key]["help_text"], :present?, "missing seeded help_text for #{key}"
    end
    assert_includes content["known_applicants"]["prompt"], "{{year}}"
  end

  test "migration plain insert seeds a valid active version without writing an ActionLog row" do
    ProspectiveApplication.update_all(prospective_questionnaire_id: nil)
    ProspectiveQuestionnaire.delete_all

    assert_no_difference "ActionLog.count" do
      now = Time.current
      CreateProspectiveQuestionnaire::Questionnaire.insert!({
        title: CreateProspectiveQuestionnaire::INITIAL_TITLE,
        active: true,
        content: JSON.generate(CreateProspectiveQuestionnaire::INITIAL_CONTENT),
        created_at: now,
        updated_at: now
      })
    end

    assert_equal 1, ProspectiveQuestionnaire.active.count
    seeded = ProspectiveQuestionnaire.active_version
    assert_equal CreateProspectiveQuestionnaire::INITIAL_TITLE, seeded.title
    assert_predicate seeded, :valid?
    assert_includes seeded.wording_for(:known_applicants, year: 2027).prompt, "2027"
  end

  test "audit_model writes an ActionLog row on create, update, and destroy" do
    created = nil

    assert_difference "ActionLog.count", 1 do
      created = @active.duplicate!(person: @vc)
    end
    assert_equal "prospective-questionnaire-create", ActionLog.order(:id).last.event

    assert_difference "ActionLog.count", 1 do
      created.update!(title: "Renamed Draft")
    end
    assert_equal "prospective-questionnaire-update", ActionLog.order(:id).last.event

    assert_difference "ActionLog.count", 1 do
      created.destroy!
    end
    assert_equal "prospective-questionnaire-delete", ActionLog.order(:id).last.event
  end

  test "validates title and every fixed question prompt" do
    version = ProspectiveQuestionnaire.new(title: "   ", content: ProspectiveQuestionnaire.default_content)

    assert_not version.valid?
    assert_includes version.errors[:title], "Title can't be blank."
    ProspectiveQuestionnaire::QUESTIONS.each do |question|
      assert_includes version.errors[:"#{question[:key]}_prompt"], "#{question[:title]} prompt can't be blank."
    end
  end

  test "help text is optional" do
    version = ProspectiveQuestionnaire.new_from_active
    version.title = "Minimal Prompts"
    ProspectiveQuestionnaire::QUESTION_KEYS.each do |key|
      version.public_send(:"#{key}_help_text=", "")
    end

    assert_predicate version, :valid?
  end

  test "new_from_active copies wording from the active version and starts inactive" do
    built = ProspectiveQuestionnaire.new_from_active

    assert_not built.active?
    assert_nil built.title
    assert_equal @active.normalized_content, built.normalized_content
  end

  test "wording_for interpolates {{year}} and escapes HTML as plain text" do
    @draft.update!(
      known_applicants_prompt: "<b>Anyone</b> applying for {{year}} & beyond? <script>alert(1)</script>",
      known_applicants_help_text: "Use <img src=x onerror=alert(1)> for {{year}}."
    )

    wording = @draft.wording_for(:known_applicants, year: 2028)

    assert_equal "&lt;b&gt;Anyone&lt;/b&gt; applying for 2028 &amp; beyond? &lt;script&gt;alert(1)&lt;/script&gt;",
                 wording.prompt
    assert_equal "Use &lt;img src=x onerror=alert(1)&gt; for 2028.", wording.help_text
    assert_predicate wording.prompt, :html_safe?
    assert_predicate wording.help_text, :html_safe?
  end

  test "wording_for raises KeyError for an unknown question key" do
    assert_raises(KeyError) { @active.wording_for(:nonexistent_question, year: 2026) }
  end

  test "application#question_wording reads its linked version and falls back to active when unlinked" do
    web_app = ProspectiveApplication.create!(
      email: "web.applicant@example.com",
      year: 2027,
      status: ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION,
      prospective_questionnaire: @draft
    )
    sf_app = prospective_application(:pending_qualified)
    assert_nil sf_app.prospective_questionnaire

    assert_equal "Who else do you know applying for 2027?", web_app.question_wording(:known_applicants).prompt
    assert_includes sf_app.question_wording(:known_applicants).prompt, "2026 application year"
  end

  test "activate! activates the target and deactivates the previous version in one transaction" do
    assert_predicate @active, :active?
    assert_not @draft.active?

    @draft.activate!(person: @vc)

    assert_predicate @draft.reload, :active?
    assert_not @active.reload.active?
    assert_equal 1, ProspectiveQuestionnaire.active.count
    assert_equal @draft, ProspectiveQuestionnaire.active_version
    assert_equal @vc, @draft.updated_by_person
  end

  test "direct writes cannot leave two active versions or none" do
    # Cannot create a second active version while one is active.
    duplicate_active = ProspectiveQuestionnaire.new_from_active
    duplicate_active.title = "Second Active"
    duplicate_active.active = true
    assert_not duplicate_active.valid?
    assert_includes duplicate_active.errors[:active], "Only one questionnaire version can be active at a time."

    # Cannot flip an inactive version active directly while another is active.
    @draft.active = true
    assert_not @draft.valid?
    assert_includes @draft.errors[:active], "Only one questionnaire version can be active at a time."

    # Cannot deactivate the only active version.
    @active.active = false
    assert_not @active.valid?
    assert_includes @active.errors[:active], "At least one questionnaire version must remain active."
  end

  test "active version cannot be deleted" do
    assert_not @active.deletable?
    assert_no_difference "ProspectiveQuestionnaire.count" do
      assert_not @active.destroy
    end
    assert_includes @active.errors[:base], "The active version cannot be deleted. Activate another version first."
  end

  test "a version with applications is locked against edits and deletion, can be copied, and can still be activated" do
    ProspectiveApplication.create!(
      email: "answered@example.com",
      year: 2026,
      status: ProspectiveApplication::STATUS_PENDING,
      prospective_questionnaire: @draft
    )

    assert_predicate @draft, :locked?
    assert_not @draft.deletable?

    # Cannot edit title or wording.
    assert_not @draft.update(title: "Sneaky Rename")
    assert_includes @draft.errors[:base].join(" "), "locked"
    assert_equal "2027 Draft Wording", @draft.reload.title

    assert_not @draft.update(why_volunteer_prompt: "Changed prompt")
    assert_includes @draft.errors[:base].join(" "), "locked"

    # Cannot delete.
    assert_no_difference "ProspectiveQuestionnaire.count" do
      assert_not @draft.destroy
    end
    assert_includes @draft.errors[:base].join(" "), "cannot be deleted"

    # Can still be copied into a new editable inactive version.
    copy = @draft.duplicate!(person: @vc)
    assert_predicate copy, :persisted?
    assert_not copy.active?
    assert_not copy.locked?
    assert_equal "2027 Draft Wording (Copy)", copy.title
    assert_equal @draft.normalized_content, copy.normalized_content

    # Can still be activated (swapping active without editing wording).
    @draft.activate!(person: @vc)
    assert_predicate @draft.reload, :active?
    assert_not @active.reload.active?
    assert_equal 1, ProspectiveQuestionnaire.active.count
  end
end
