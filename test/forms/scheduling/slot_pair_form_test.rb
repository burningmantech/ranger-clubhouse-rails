# frozen_string_literal: true

require "test_helper"

class Scheduling::SlotPairFormTest < ActiveSupport::TestCase
  setup do
    @gd_training = Position.create!(id: Position::GREEN_DOT_TRAINING, title: "Green Dot Training", active: true)
    @gd_trainer = Position.create!(id: Position::GREEN_DOT_TRAINER, title: "Green Dot Trainer", active: true)
    @gd_mentee = Position.create!(title: "Green Dot Mentee", active: true)
    @gd_mentor = Position.create!(title: "Green Dot Mentor", active: true)
    @hq_window_training = Position.create!(id: Position::HQ_FULL_TRAINING,
                                           title: "HQ Window Training", active: true)
    @hq_trainer = Position.create!(id: Position::HQ_TRAINER, title: "HQ Trainer", active: true)
    @unpaired_training = Position.create!(title: "IMS Training", active: true)
    @bare_mentee = Position.create!(title: "Mentee", active: true)
    @general_mentor = Position.create!(id: Position::MENTOR, title: "Mentor", active: true)
    @trainee_crew = Position.create!(title: "Trainee Crew", active: true)
  end

  def valid_slot_attrs(position: @gd_training, **overrides)
    {
      position_id: position.id,
      description: "Playa Session",
      timezone: "America/Los_Angeles",
      venue: Slot::VENUE_EVENT_SEASON,
      begins: "2026-08-25 09:00",
      ends: "2026-08-25 12:00",
      url: "https://example.com/training",
      max: 20,
      active: true
    }.merge(overrides)
  end

  def valid_partner_attrs(position: @gd_trainer, **overrides)
    {
      position_id: position.id,
      begins: "2026-08-25 08:30",
      ends: "2026-08-25 12:30",
      url: "https://example.com/trainer",
      max: 4,
      active: false
    }.merge(overrides)
  end

  test "model_name is SlotPair and persisted? is false" do
    form = Scheduling::SlotPairForm.new

    assert_equal "SlotPair", form.model_name.name
    assert_not form.persisted?
  end

  test "finds default partner by swapped title for Training and Mentee" do
    training_form = Scheduling::SlotPairForm.new(slot: { position_id: @gd_training.id })
    assert_equal @gd_trainer.id, training_form.default_partner&.id

    mentee_form = Scheduling::SlotPairForm.new(slot: { position_id: @gd_mentee.id })
    assert_equal @gd_mentor.id, mentee_form.default_partner&.id
  end

  test "finds default partner by Position::TRAINERS when titles differ and returns nil when unpaired" do
    hq_form = Scheduling::SlotPairForm.new(slot: { position_id: @hq_window_training.id })
    assert_equal @hq_trainer.id, hq_form.default_partner&.id

    unpaired_form = Scheduling::SlotPairForm.new(slot: { position_id: @unpaired_training.id })
    assert_nil unpaired_form.default_partner
  end

  test "Position::MENTOR is never offered or picked even for a position titled Mentee" do
    blank_form = Scheduling::SlotPairForm.new
    assert_not_includes blank_form.partner_positions.map(&:id), Position::MENTOR

    mentee_form = Scheduling::SlotPairForm.new(slot: { position_id: @bare_mentee.id })
    assert_not_includes mentee_form.partner_positions.map(&:id), Position::MENTOR
    assert_nil mentee_form.default_partner
  end

  test "position matching uses whole words so Trainee Crew is on neither list" do
    form = Scheduling::SlotPairForm.new

    assert_not_includes form.slot_positions.map(&:id), @trainee_crew.id
    assert_not_includes form.partner_positions.map(&:id), @trainee_crew.id
    assert_includes form.slot_positions.map(&:id), @gd_training.id
    assert_includes form.slot_positions.map(&:id), @gd_mentee.id
    assert_includes form.partner_positions.map(&:id), @gd_trainer.id
    assert_includes form.partner_positions.map(&:id), @gd_mentor.id
  end

  test "save stores both slots with shared fields equal and own fields different" do
    form = Scheduling::SlotPairForm.new(
      slot: valid_slot_attrs(description: "Morning", timezone: "UTC", venue: Slot::VENUE_VIRTUAL,
                             url: "https://example.com/a", max: 25, active: true),
      partner: valid_partner_attrs(description: "Ignored", timezone: "America/Denver",
                                   venue: Slot::VENUE_NON_EVENT, url: "https://example.com/b",
                                   max: 5, active: false)
    )

    assert_difference "Slot.count", 2 do
      assert form.save
    end

    slot = form.slot.reload
    partner = form.partner.reload
    assert_equal "Morning", slot.description
    assert_equal "Morning", partner.description
    assert_equal "UTC", slot.timezone
    assert_equal "UTC", partner.timezone
    assert_equal Slot::VENUE_VIRTUAL, slot.venue
    assert_equal Slot::VENUE_VIRTUAL, partner.venue
    assert_equal "https://example.com/a", slot.url
    assert_equal "https://example.com/b", partner.url
    assert_equal 25, slot.max
    assert_equal 5, partner.max
    assert slot.active
    assert_not partner.active
    assert_not_equal slot.begins, partner.begins
    assert_not_equal slot.ends, partner.ends
  end

  test "blank partner times inherit both or individually from slot" do
    both_blank = Scheduling::SlotPairForm.new(
      slot: valid_slot_attrs,
      partner: valid_partner_attrs(begins: "", ends: "")
    )
    assert both_blank.save
    assert_equal both_blank.slot.begins, both_blank.partner.begins
    assert_equal both_blank.slot.ends, both_blank.partner.ends

    end_blank = Scheduling::SlotPairForm.new(
      slot: valid_slot_attrs,
      partner: valid_partner_attrs(begins: "2026-08-25 08:30", ends: "")
    )
    assert end_blank.save
    assert_equal Time.zone.parse("2026-08-25 08:30"), end_blank.partner.begins
    assert_equal end_blank.slot.ends, end_blank.partner.ends
  end

  test "failed save restores inherited blank partner times to nil" do
    form = Scheduling::SlotPairForm.new(
      slot: valid_slot_attrs(max: ""),
      partner: valid_partner_attrs(begins: "2026-08-25 08:30", ends: "")
    )

    assert_no_difference "Slot.count" do
      assert_not form.save
    end

    assert_equal Time.zone.parse("2026-08-25 08:30"), form.partner.begins
    assert_nil form.partner.ends
  end

  test "unreadable partner time is an error rather than inherited" do
    form = Scheduling::SlotPairForm.new(
      slot: valid_slot_attrs,
      partner: valid_partner_attrs(begins: "not a date")
    )

    assert_no_difference "Slot.count" do
      assert_not form.save
    end

    assert_not_empty form.partner.errors[:begins]
    assert form.errors[:base].any? { |msg| msg.start_with?("#{Scheduling::SlotPairForm::PARTNER_LABEL}:") }
  end

  test "Mentee pair links slot to partner and Training pair does not" do
    mentee_form = Scheduling::SlotPairForm.new(
      slot: valid_slot_attrs(position: @gd_mentee),
      partner: valid_partner_attrs(position: @gd_mentor, begins: "2026-08-25 06:00")
    )
    assert mentee_form.save
    assert_equal mentee_form.partner.id, mentee_form.slot.reload.trainer_slot_id
    assert_nil mentee_form.partner.reload.trainer_slot_id

    training_form = Scheduling::SlotPairForm.new(
      slot: valid_slot_attrs(position: @gd_training),
      partner: valid_partner_attrs(position: @gd_trainer)
    )
    assert training_form.save
    assert_nil training_form.slot.reload.trainer_slot_id
    assert_nil training_form.partner.reload.trainer_slot_id
  end

  test "invalid slot or partner saves neither and labels the failing side" do
    bad_slot = Scheduling::SlotPairForm.new(
      slot: valid_slot_attrs(ends: "2026-08-25 08:00"),
      partner: valid_partner_attrs
    )
    assert_no_difference "Slot.count" do
      assert_not bad_slot.save
    end
    assert bad_slot.errors[:base].any? { |msg| msg.start_with?("#{Scheduling::SlotPairForm::SLOT_LABEL}:") }

    bad_partner = Scheduling::SlotPairForm.new(
      slot: valid_slot_attrs,
      partner: valid_partner_attrs(max: "")
    )
    assert_no_difference "Slot.count" do
      assert_not bad_partner.save
    end
    assert bad_partner.errors[:base].any? { |msg| msg.start_with?("#{Scheduling::SlotPairForm::PARTNER_LABEL}:") }
  end

  test "refuses mismatched pairs and Position::MENTOR" do
    mismatched = Scheduling::SlotPairForm.new(
      slot: valid_slot_attrs(position: @gd_training),
      partner: valid_partner_attrs(position: @gd_mentor)
    )
    assert_no_difference "Slot.count" do
      assert_not mismatched.save
    end
    assert_not_empty mismatched.partner.errors[:position_id]

    with_general_mentor = Scheduling::SlotPairForm.new(
      slot: valid_slot_attrs(position: @gd_mentee),
      partner: valid_partner_attrs(position: @general_mentor)
    )
    assert_no_difference "Slot.count" do
      assert_not with_general_mentor.save
    end
    assert_not_empty with_general_mentor.partner.errors[:position_id]
  end

  test "training pair refuses trainer slot outside the match window and accepts 30 minutes early" do
    too_early = Scheduling::SlotPairForm.new(
      slot: valid_slot_attrs(begins: "2026-08-25 09:00", ends: "2026-08-25 12:00"),
      partner: valid_partner_attrs(begins: "2026-08-25 07:00", ends: "2026-08-25 12:30")
    )
    assert_no_difference "Slot.count" do
      assert_not too_early.save
    end
    expected_msg = "The trainer slot must start no earlier than an hour before the training slot starts " \
                   "and no later than when the training slot ends."
    assert_includes too_early.partner.errors[:begins], expected_msg
    assert_includes too_early.errors[:base], "#{Scheduling::SlotPairForm::PARTNER_LABEL}: #{expected_msg}"

    after_end = Scheduling::SlotPairForm.new(
      slot: valid_slot_attrs(begins: "2026-08-25 09:00", ends: "2026-08-25 12:00"),
      partner: valid_partner_attrs(begins: "2026-08-25 12:30", ends: "2026-08-25 14:00")
    )
    assert_no_difference "Slot.count" do
      assert_not after_end.save
    end
    assert_not_empty after_end.partner.errors[:begins]

    thirty_min_early = Scheduling::SlotPairForm.new(
      slot: valid_slot_attrs(begins: "2026-08-25 09:00", ends: "2026-08-25 12:00"),
      partner: valid_partner_attrs(begins: "2026-08-25 08:30", ends: "2026-08-25 12:30")
    )
    assert_difference "Slot.count", 2 do
      assert thirty_min_early.save
    end
  end

  test "copied slot errors are not echoed on partner" do
    backwards = Scheduling::SlotPairForm.new(
      slot: valid_slot_attrs(begins: "2026-08-25 12:00", ends: "2026-08-25 09:00"),
      partner: valid_partner_attrs(begins: "", ends: "")
    )
    assert_no_difference "Slot.count" do
      assert_not backwards.save
    end
    assert_equal 1, backwards.errors[:base].size
    assert backwards.errors[:base].first.start_with?("#{Scheduling::SlotPairForm::SLOT_LABEL}:")
    assert_empty backwards.partner.errors

    bad_venue = Scheduling::SlotPairForm.new(
      slot: valid_slot_attrs(venue: "moon"),
      partner: valid_partner_attrs
    )
    assert_no_difference "Slot.count" do
      assert_not bad_venue.save
    end
    assert_equal 1, bad_venue.errors[:base].size
    assert bad_venue.errors[:base].first.start_with?("#{Scheduling::SlotPairForm::SLOT_LABEL}:")
    assert_empty bad_venue.partner.errors
  end

  test "partner ending before inherited slot start reports the error on partner ends" do
    form = Scheduling::SlotPairForm.new(
      slot: valid_slot_attrs(begins: "2026-08-25 09:00", ends: "2026-08-25 12:00"),
      partner: valid_partner_attrs(begins: "", ends: "2026-08-25 08:00")
    )
    assert_no_difference "Slot.count" do
      assert_not form.save
    end
    expected_msg = "The end time must be after the start time copied from the other slot."
    assert_empty form.partner.errors[:begins]
    assert_includes form.partner.errors[:ends], expected_msg
    assert_equal ["#{Scheduling::SlotPairForm::PARTNER_LABEL}: #{expected_msg}"], form.errors[:base]
  end

  test "blank partner end does not echo backwards first-slot times onto partner start" do
    form = Scheduling::SlotPairForm.new(
      slot: valid_slot_attrs(begins: "2026-08-25 12:00", ends: "2026-08-25 09:00"),
      partner: valid_partner_attrs(begins: "2026-08-25 11:00", ends: "")
    )
    assert_no_difference "Slot.count" do
      assert_not form.save
    end
    assert_equal 1, form.errors[:base].size
    assert form.errors[:base].first.start_with?("#{Scheduling::SlotPairForm::SLOT_LABEL}:")
    assert_empty form.partner.errors
  end

  test "the two slots cannot share a position while Mentor - Radio Trainer stays on the lists" do
    both_words = Position.create!(title: "Radio Training Trainer", active: true)
    radio_mentor_trainer = Position.create!(title: "Mentor - Radio Trainer", active: true)

    form = Scheduling::SlotPairForm.new(slot: { position_id: both_words.id })
    assert_includes form.slot_positions.map(&:id), both_words.id
    assert_not_includes form.partner_positions.map(&:id), both_words.id
    assert_includes form.partner_positions.map(&:id), radio_mentor_trainer.id

    mentee_form = Scheduling::SlotPairForm.new(slot: { position_id: @gd_mentee.id })
    assert_includes mentee_form.partner_positions.map(&:id), radio_mentor_trainer.id

    same_position = Scheduling::SlotPairForm.new(
      slot: valid_slot_attrs(position: both_words),
      partner: valid_partner_attrs(position: both_words)
    )
    assert_no_difference "Slot.count" do
      assert_not same_position.save
    end
    assert_includes same_position.partner.errors[:position_id], "Pick a Trainer position from the list."
  end

  test "mentee pair requires starts within 12 hours of each other" do
    year_later = Scheduling::SlotPairForm.new(
      slot: valid_slot_attrs(position: @gd_mentee, begins: "2026-08-25 09:00", ends: "2026-08-25 12:00"),
      partner: valid_partner_attrs(position: @gd_mentor, begins: "2027-08-25 09:00", ends: "2027-08-25 12:00")
    )
    assert_no_difference "Slot.count" do
      assert_not year_later.save
    end
    assert_includes year_later.partner.errors[:begins],
                    "The two slots must start within 12 hours of each other."

    next_day = Scheduling::SlotPairForm.new(
      slot: valid_slot_attrs(position: @gd_mentee, begins: "2026-08-25 09:00", ends: "2026-08-25 12:00"),
      partner: valid_partner_attrs(position: @gd_mentor, begins: "2026-08-26 09:00", ends: "2026-08-26 12:00")
    )
    assert_no_difference "Slot.count" do
      assert_not next_day.save
    end
    assert_includes next_day.partner.errors[:begins],
                    "The two slots must start within 12 hours of each other."

    six_hours_apart = Scheduling::SlotPairForm.new(
      slot: valid_slot_attrs(position: @gd_mentee, begins: "2026-08-25 09:00", ends: "2026-08-25 12:00"),
      partner: valid_partner_attrs(position: @gd_mentor, begins: "2026-08-25 15:00", ends: "2026-08-25 18:00")
    )
    assert_difference "Slot.count", 2 do
      assert six_hours_apart.save
    end

    twelve_hours_apart = Scheduling::SlotPairForm.new(
      slot: valid_slot_attrs(position: @gd_mentee, begins: "2026-08-25 09:00", ends: "2026-08-25 12:00"),
      partner: valid_partner_attrs(position: @gd_mentor, begins: "2026-08-25 21:00", ends: "2026-08-25 23:00")
    )
    assert_difference "Slot.count", 2 do
      assert twelve_hours_apart.save
    end
  end

  test "training outside Position::TRAINERS uses the 12-hour start gap" do
    two_hours_early = Scheduling::SlotPairForm.new(
      slot: valid_slot_attrs(position: @unpaired_training, begins: "2026-08-25 09:00", ends: "2026-08-25 12:00"),
      partner: valid_partner_attrs(position: @hq_trainer, begins: "2026-08-25 07:00", ends: "2026-08-25 12:30")
    )
    assert_difference "Slot.count", 2 do
      assert two_hours_early.save
    end

    year_later = Scheduling::SlotPairForm.new(
      slot: valid_slot_attrs(position: @unpaired_training, begins: "2026-08-25 09:00", ends: "2026-08-25 12:00"),
      partner: valid_partner_attrs(position: @hq_trainer, begins: "2027-08-25 09:00", ends: "2027-08-25 12:00")
    )
    assert_no_difference "Slot.count" do
      assert_not year_later.save
    end
    assert_includes year_later.partner.errors[:begins],
                    "The two slots must start within 12 hours of each other."
  end

  test "training with a trainer outside Position::TRAINERS is saved" do
    form = Scheduling::SlotPairForm.new(
      slot: valid_slot_attrs(position: @gd_training, begins: "2026-08-25 09:00", ends: "2026-08-25 12:00"),
      partner: valid_partner_attrs(position: @hq_trainer, begins: "2026-08-25 07:00", ends: "2026-08-25 12:30")
    )
    assert_difference "Slot.count", 2 do
      assert form.save
    end
  end

  test "backwards trainer times produce one error rather than also checking the trainer window" do
    form = Scheduling::SlotPairForm.new(
      slot: valid_slot_attrs(position: @gd_training, begins: "2026-08-25 09:00", ends: "2026-08-25 12:00"),
      partner: valid_partner_attrs(position: @gd_trainer, begins: "2026-08-25 13:00", ends: "2026-08-25 11:00")
    )
    assert_no_difference "Slot.count" do
      assert_not form.save
    end
    assert_equal 1, form.errors[:base].size
  end

  test "training_trainer_titles returns Position::TRAINERS titles for one, several, or none" do
    Position.create!(id: Position::TRAINING, title: "Training", active: true)
    Position.create!(id: Position::TRAINER, title: "Trainer", active: true)
    Position.create!(id: Position::TRAINER_ASSOCIATE, title: "Trainer - Associate", active: true)
    Position.create!(id: Position::TRAINER_UBER, title: "Trainer - Uber", active: true)

    one = Scheduling::SlotPairForm.new(slot: { position_id: @gd_training.id })
    assert_equal ["Green Dot Trainer"], one.training_trainer_titles

    several = Scheduling::SlotPairForm.new(slot: { position_id: Position::TRAINING })
    assert_equal ["Trainer", "Trainer - Associate", "Trainer - Uber"], several.training_trainer_titles

    unpaired = Scheduling::SlotPairForm.new(slot: { position_id: @unpaired_training.id })
    assert_equal [], unpaired.training_trainer_titles

    blank = Scheduling::SlotPairForm.new
    assert_equal [], blank.training_trainer_titles
  end
end
