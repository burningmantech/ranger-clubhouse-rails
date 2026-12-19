# frozen_string_literal: true

require "test_helper"

class VolunteerApplicationFormTest < ActiveSupport::TestCase
  include ActiveSupport::Testing::TimeHelpers
  test "an answer changed through the link drops the review and the flags made against the old one" do
    application = ProspectiveApplication.create!(
      email: "edited@example.com", year: 2026, status: ProspectiveApplication::STATUS_PENDING,
      why_volunteer: "The first answer, which the coordinators read.",
      why_volunteer_review: ProspectiveApplication::WHY_VOLUNTEER_REVIEW_OKAY,
      handles: "DustyFox\nPlayaOwl\nStarlight\nSunburst\nCompass", problem_handles: "DustyFox: taken"
    )

    same = VolunteerApplicationForm.from_application(application)
    assert_equal :saved, same.save_received_step(application, "why_volunteer")
    assert_equal ProspectiveApplication::WHY_VOLUNTEER_REVIEW_OKAY, application.reload.why_volunteer_review

    changed = VolunteerApplicationForm.from_application(application)
    changed.why_volunteer = "A different answer that nobody has read yet."
    assert_equal :saved, changed.save_received_step(application, "why_volunteer")
    assert_equal ProspectiveApplication::WHY_VOLUNTEER_REVIEW_UNREVIEWED, application.reload.why_volunteer_review
    assert_equal "DustyFox: taken", application.problem_handles

    handles = VolunteerApplicationForm.from_application(application)
    handles.handle_1 = "Moonbeam"
    assert_equal :saved, handles.save_received_step(application, "handles")
    assert_nil application.reload.problem_handles
  end

  test "why_volunteer refuses blank and 19-character answers with messages that name the field and say the fix" do
    blank_form = VolunteerApplicationForm.new(why_volunteer: "   \n\n\t  ")
    assert_not blank_form.valid?(:why_volunteer)
    assert_equal ["Enter why you wish to become a Ranger."], blank_form.errors[:why_volunteer]

    short_form = VolunteerApplicationForm.new(why_volunteer: "1234567890123456789")
    assert_not short_form.valid?(:why_volunteer)
    assert_match(/at least 20 characters/i, short_form.errors[:why_volunteer].first)
    assert_match(/Add a bit more detail/, short_form.errors[:why_volunteer].first)
    assert_equal "1234567890123456789", short_form.why_volunteer
  end

  test "why_volunteer collapses whitespace runs and blank lines before measuring and saving" do
    padded = VolunteerApplicationForm.new(why_volunteer: "  I   want\n\n\n   to help  ")
    assert_equal "I want\nto help", padded.cleaned_why_volunteer
    assert_equal 14, padded.cleaned_why_volunteer.length
    assert_not padded.valid?(:why_volunteer)

    valid = VolunteerApplicationForm.new(
      why_volunteer: "  I   want to help\r\n\r\n\r\n  keep Black   Rock City safe.  "
    )
    assert valid.valid?(:why_volunteer)
    assert_equal "I want to help\nkeep Black Rock City safe.", valid.cleaned_why_volunteer
  end

  test "why_volunteer refuses text that exceeds the database text column byte limit" do
    oversized = VolunteerApplicationForm.new(why_volunteer: "a" * (VolunteerApplicationForm::WHY_MAX_BYTES + 1))
    assert_not oversized.valid?(:why_volunteer)
    assert_match(/too long/i, oversized.errors[:why_volunteer].first)
  end

  test "handles keeps hyphens, apostrophes, and periods inside a handle and removes other punctuation" do
    form = VolunteerApplicationForm.new(
      handle_1: "Spider-Man",
      handle_2: "O'Neil",
      handle_3: "Hawk!!",
      handle_4: "Dr. Pepper",
      handle_5: "  \"Moonbeam\"...  "
    )

    assert form.valid?(:handles), form.errors.full_messages.join(" ")
    assert_equal ["Spider-Man", "O'Neil", "Hawk", "Dr. Pepper", "Moonbeam"], form.cleaned_handles
    assert_equal "Spider-Man\nO'Neil\nHawk\nDr. Pepper\nMoonbeam", form.attributes_for_step(:handles)[:handles]
  end

  test "handles converts curly apostrophes and collapses embedded newlines inside one box" do
    form = VolunteerApplicationForm.new(
      handle_1: "O\u2019Connor",
      handle_2: "Dusty\nTrail",
      handle_3: "-Cedar-",
      handle_4: "Name.O'Neil",
      handle_5: "Sunburst"
    )

    assert form.valid?(:handles), form.errors.full_messages.join(" ")
    assert_equal ["O'Connor", "Dusty Trail", "Cedar", "Name.O'Neil", "Sunburst"], form.cleaned_handles
  end

  test "handles refuses blank boxes, short handles, overlong handles, and handles containing Ranger" do
    form = VolunteerApplicationForm.new(
      handle_1: "!!!",
      handle_2: "A-B-C",
      handle_3: "Ranger Bob",
      handle_4: "a" * (Person::CALLSIGN_MAX_LENGTH + 1),
      handle_5: "Stranger"
    )

    assert_not form.valid?(:handles)
    assert_match(/Callsign 1 can't be blank/, form.errors[:handle_1].first)
    assert_match(/Callsign 2 must have at least four letters or numbers/, form.errors[:handle_2].first)
    assert_match(/Callsign 3 cannot include the word "Ranger"/, form.errors[:handle_3].first)
    assert_match(/Callsign 4 must be #{Person::CALLSIGN_MAX_LENGTH} characters or fewer/, form.errors[:handle_4].first)
    assert_empty form.errors[:handle_5]
  end

  test "handles counts duplicates using WordUtils.normalize_word and names the box to fill" do
    form = VolunteerApplicationForm.new(
      handle_1: "Spider-Man",
      handle_2: "O'Neil",
      handle_3: "Spiderman",
      handle_4: "Hawk!!",
      handle_5: "hawk"
    )

    assert_not form.valid?(:handles)
    assert_empty form.errors[:handle_1]
    assert_empty form.errors[:handle_2]
    assert_equal ["Callsign 3 is the same as Callsign 1. Enter a different callsign."],
                 form.errors[:handle_3]
    assert_empty form.errors[:handle_4]
    assert_equal ["Callsign 5 is the same as Callsign 4. Enter a different callsign."],
                 form.errors[:handle_5]
  end

  test "for_more_handles starts blank regardless of stored handles and refuses repeats of rejected handles after normalizing" do
    app = ProspectiveApplication.new(
      email: "more.handles@example.com",
      year: 2026,
      handles: "OldOne\nOldTwo\nOldThree\nOldFour\nOldFive",
      rejected_handles: [
        { "handles" => ["Dusty Dawn", "O'Neil"], "message" => "Too close to active Rangers." },
        { "handles" => ["Spider-Man"], "message" => "Trademarked." }
      ]
    )

    blank_form = VolunteerApplicationForm.for_more_handles(app)
    VolunteerApplicationForm::HANDLE_ATTRIBUTES.each do |attr|
      assert_nil blank_form.public_send(attr), "expected #{attr} to start blank"
    end

    blank_form.assign_attributes(
      handle_1: "dusty-dawn!!",
      handle_2: "O'Neil",
      handle_3: "SPIDERMAN",
      handle_4: "Sunburst",
      handle_5: "Compass"
    )
    assert_not blank_form.valid?(:handles)
    assert_match(/Callsign 1.*dusty-dawn.*Dusty Dawn.*already turned down/i, blank_form.errors[:handle_1].first)
    assert_match(/Callsign 2.*O'Neil.*already turned down/i, blank_form.errors[:handle_2].first)
    assert_match(/Callsign 3.*SPIDERMAN.*Spider-Man.*already turned down/i, blank_form.errors[:handle_3].first)
    assert_empty blank_form.errors[:handle_4]
    assert_empty blank_form.errors[:handle_5]

    blank_form.assign_attributes(
      handle_1: "DesertFox",
      handle_2: "PlayaOwl",
      handle_3: "Starlight",
      handle_4: "Sunburst",
      handle_5: "Compass"
    )
    assert blank_form.valid?(:handles), blank_form.errors.full_messages.join(" ")
  end

  test "known_rangers and known_applicants accept blank answers as empty strings and collapse punctuation runs" do
    blank_form = VolunteerApplicationForm.new(known_rangers: nil, known_applicants: "   ")
    assert blank_form.valid?(:known_rangers)
    assert blank_form.valid?(:known_applicants)
    assert_equal "", blank_form.attributes_for_step(:known_rangers)[:known_rangers]
    assert_equal "", blank_form.attributes_for_step(:known_applicants)[:known_applicants]

    messy = VolunteerApplicationForm.new(
      known_rangers: "  Dusty,,,   Moonbeam!! O'Neil---Spider-Man... (Camp Alpha), Firecracker  ",
      known_applicants: "River,,, Stone???  Alex!!!"
    )
    assert messy.valid?(:known_rangers)
    assert messy.valid?(:known_applicants)
    assert_equal "Dusty, Moonbeam! O'Neil-Spider-Man. (Camp Alpha), Firecracker", messy.cleaned_known_rangers
    assert_equal "River, Stone? Alex!", messy.cleaned_known_applicants
  end

  test "known_rangers and known_applicants refuse answers over 255 characters" do
    too_long = "Dusty " * 50
    form = VolunteerApplicationForm.new(known_rangers: too_long, known_applicants: too_long)

    assert_not form.valid?(:known_rangers)
    assert_match(/Rangers You Know must be 255 characters or fewer/, form.errors[:known_rangers].first)

    assert_not form.valid?(:known_applicants)
    assert_match(/Other Applicants You Know must be 255 characters or fewer/, form.errors[:known_applicants].first)
  end

  test "resume_step_for derives progress strictly from saved answers" do
    app = ProspectiveApplication.new(email: "resume@example.com", year: 2026)
    assert_equal "why_volunteer", VolunteerApplicationForm.resume_step_for(app)

    app.why_volunteer = "I want to help Black Rock City stay safe."
    assert_equal "handles", VolunteerApplicationForm.resume_step_for(app)

    app.handles = "Spider-Man\nO'Neil\nHawk\nMoonbeam\nSunburst"
    assert_equal "known_rangers", VolunteerApplicationForm.resume_step_for(app)

    app.known_rangers = "Dusty Trails"
    assert_equal "known_applicants", VolunteerApplicationForm.resume_step_for(app)

    app.known_applicants = "River Stone"
    assert_equal "contact_details", VolunteerApplicationForm.resume_step_for(app)

    # Known rangers left blank, known applicants answered: resume at contact_details.
    app.known_rangers = ""
    assert_equal "contact_details", VolunteerApplicationForm.resume_step_for(app)
  end

  test "missing_prerequisite_for blocks skipping unanswered required questions but allows blank optional ones" do
    app = ProspectiveApplication.new(email: "prereq@example.com", year: 2026)

    assert_nil VolunteerApplicationForm.missing_prerequisite_for(app, "why_volunteer")
    assert_equal "why_volunteer", VolunteerApplicationForm.missing_prerequisite_for(app, "handles")
    assert_equal "why_volunteer", VolunteerApplicationForm.missing_prerequisite_for(app, "known_rangers")

    app.why_volunteer = "I want to help Black Rock City stay safe."
    assert_nil VolunteerApplicationForm.missing_prerequisite_for(app, "handles")
    assert_equal "handles", VolunteerApplicationForm.missing_prerequisite_for(app, "known_rangers")
    assert_equal "handles", VolunteerApplicationForm.missing_prerequisite_for(app, "contact_details")

    app.handles = "Spider-Man\nO'Neil\nHawk\nMoonbeam\nSunburst"
    assert_nil VolunteerApplicationForm.missing_prerequisite_for(app, "known_rangers")
    assert_nil VolunteerApplicationForm.missing_prerequisite_for(app, "known_applicants")
    assert_nil VolunteerApplicationForm.missing_prerequisite_for(app, "contact_details")
  end

  test "contact_details requires every field and enforces US, Canada, and Australia state rules" do
    blank_form = VolunteerApplicationForm.new
    assert_not blank_form.valid?(:contact_details)
    %i[first_name last_name country street city postal_code phone].each do |attr|
      assert_not_empty blank_form.errors[attr], "expected error on #{attr}"
    end
    assert_empty blank_form.errors[:state]

    { "US" => "CA", "CA" => "BC", "AU" => "NSW" }.each do |country_code, valid_state|
      missing_state = VolunteerApplicationForm.new(valid_contact_attrs(country: country_code, state: ""))
      assert_not missing_state.valid?(:contact_details), "expected #{country_code} to require state"
      assert_not_empty missing_state.errors[:state]

      bad_state = VolunteerApplicationForm.new(valid_contact_attrs(country: country_code, state: "ZZ"))
      assert_not bad_state.valid?(:contact_details), "expected #{country_code} to reject ZZ"
      assert_not_empty bad_state.errors[:state]

      good_phone = country_code == "AU" ? "+61 2 9374 4000" : "+1 775 555 0199"
      good_form = VolunteerApplicationForm.new(
        valid_contact_attrs(country: country_code, state: valid_state, phone: good_phone)
      )
      assert good_form.valid?(:contact_details), good_form.errors.full_messages.join(" ")
      assert_equal valid_state, good_form.attributes_for_step(:contact_details)[:state]
    end
  end

  test "contact_details stores an empty string, never nil, for countries without states" do
    form = VolunteerApplicationForm.new(
      valid_contact_attrs(country: "GB", state: "CA", postal_code: "SW1A 1AA", phone: "+44 20 7946 0958")
    )
    assert form.valid?(:contact_details), form.errors.full_messages.join(" ")
    assert_equal "", form.attributes_for_step(:contact_details)[:state]

    nil_state_form = VolunteerApplicationForm.new(
      valid_contact_attrs(country: "GB", state: nil, postal_code: "SW1A 1AA", phone: "0121 496 0497")
    )
    assert nil_state_form.valid?(:contact_details), nil_state_form.errors.full_messages.join(" ")
    assert_equal "", nil_state_form.attributes_for_step(:contact_details)[:state]
    assert_equal "+441214960497", nil_state_form.attributes_for_step(:contact_details)[:phone]
  end

  test "contact_details enforces Person column length limits and international phone parsing" do
    overlong = VolunteerApplicationForm.new(
      first_name: "A" * 51,
      last_name: "B" * 51,
      street: "C" * 129,
      city: "D" * 51,
      state: "NV",
      postal_code: "1" * 11,
      country: "US",
      phone: "not-a-phone"
    )

    assert_not overlong.valid?(:contact_details)
    assert_match(/50 characters or fewer/, overlong.errors[:first_name].first)
    assert_match(/50 characters or fewer/, overlong.errors[:last_name].first)
    assert_match(/128 characters or fewer/, overlong.errors[:street].first)
    assert_match(/50 characters or fewer/, overlong.errors[:city].first)
    assert_match(/10 characters or fewer/, overlong.errors[:postal_code].first)
    assert_equal [VolunteerApplicationForm::PHONE_INVALID_MESSAGE], overlong.errors[:phone]

    unknown_country = VolunteerApplicationForm.new(valid_contact_attrs(country: "ZZ"))
    assert_not unknown_country.valid?(:contact_details)
    assert_match(/Select a country from the list/, unknown_country.errors[:country].first)

    # Ambiguous phone for GB (also valid US number without +1) is refused as Person refuses it.
    ambiguous = VolunteerApplicationForm.new(
      valid_contact_attrs(country: "GB", state: "", postal_code: "SW1A 1AA", phone: "(775) 555-0199")
    )
    assert_not ambiguous.valid?(:contact_details)
    assert_not_empty ambiguous.errors[:phone]
  end

  test "an application accepted by contact_details builds a valid Person account in Create Prospectives" do
    previous_person = Current.person

    travel_to Time.zone.local(2026, 5, 15, 12, 0, 0) do
      [
        {
          email: "us.applicant@example.com",
          handle: "DesertWind",
          attrs: valid_contact_attrs(country: "US", state: "NV", postal_code: "89501", phone: "(775) 555-0199"),
          expected_phone: "+17755550199",
          expected_state: "NV"
        },
        {
          email: "uk.applicant@example.com",
          handle: "LondonFog",
          attrs: valid_contact_attrs(country: "GB", state: "", postal_code: "SW1A 1AA", phone: "0121 496 0497"),
          expected_phone: "+441214960497",
          expected_state: ""
        }
      ].each do |sample|
        application = ProspectiveApplication.create!(
          email: sample[:email],
          year: 2026,
          status: ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION,
          events_attended: "2024",
          is_over_18: true,
          experience: ProspectiveApplication::EXPERIENCE_BRC1,
          why_volunteer: "I want to help keep Black Rock City safe and welcoming.",
          handles: "#{sample[:handle]}\nO'Neil\nHawk\nMoonbeam\nSunburst"
        )

        form = VolunteerApplicationForm.new(sample[:attrs])
        assert_equal :submitted, form.submit_application(application, today: Date.new(2026, 5, 15))
        assert_equal ProspectiveApplication::STATUS_PENDING, application.reload.status
        assert_equal sample[:expected_phone], application.phone
        assert_equal sample[:expected_state], application.state
        assert application.valid?(:personal_info), application.errors.full_messages.join(" ")

        application.update!(status: ProspectiveApplication::STATUS_APPROVED, approved_handle: sample[:handle])

        Current.person = person(:auditor_ranger)
        creator = ProspectiveClubhouseAccountFromApplication.new(
          application,
          reserved_handles: {},
          commit: true
        )
        creator.process

        assert_equal ProspectiveClubhouseAccountFromApplication::STATUS_CREATED, creator.status, creator.errors.join("; ")
        created = Person.find(creator.person_id)
        assert created.valid?, created.errors.full_messages.join(" ")
        assert_equal sample[:expected_phone], created.home_phone
        assert_equal sample[:expected_state], created.state
        assert_equal sample[:attrs][:country], created.country
      end
    end
  ensure
    Current.person = previous_person
  end

  private

  def valid_contact_attrs(**overrides)
    {
      first_name: "Maya",
      last_name: "Sandstorm",
      street: "123 Playa Way",
      city: "Reno",
      state: "NV",
      postal_code: "89501",
      country: "US",
      phone: "(775) 555-0199"
    }.merge(overrides)
  end
end
