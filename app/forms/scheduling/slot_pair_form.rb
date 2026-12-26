# frozen_string_literal: true

# Creates two paired slots together (Training + Trainer, or Mentee + Mentor).
# Blank partner times mean "same as the other slot".
class Scheduling::SlotPairForm
  include ActiveModel::Model

  COUNTERPARTS = { "Training" => "Trainer", "Mentee" => "Mentor" }.freeze
  SHARED_ATTRS = %w[description timezone venue].freeze
  SLOT_LABEL = "Training or Mentee Slot"
  PARTNER_LABEL = "Trainer or Mentor Slot"
  # Catches a wrong day or year; real pairs are at most 6 hours apart bar two.
  MAX_START_GAP = 12.hours

  attr_reader :slot, :partner

  validate :validate_pair

  def self.model_name
    ActiveModel::Name.new(self, nil, "SlotPair")
  end

  def initialize(slot: {}, partner: {})
    @slot = Slot.new((slot || {}).to_h.stringify_keys)
    @partner = Slot.new((partner || {}).to_h.stringify_keys.merge(@slot.attributes.slice(*SHARED_ATTRS)))
  end

  def persisted?
    false
  end

  def slot_positions
    all_positions.select { |position| slot_kind(position) }
  end

  def partner_positions
    kind = slot_kind(slot_position)
    words = kind ? [COUNTERPARTS[kind]] : COUNTERPARTS.values
    pattern = word_pattern(words)

    all_positions.select do |position|
      position.id != Position::MENTOR && position.id != slot.position_id && position.title.match?(pattern)
    end
  end

  def default_partner
    position = slot_position
    kind = slot_kind(position)
    return nil unless kind

    candidates = partner_positions
    expected = position.title.gsub(word_pattern(kind), COUNTERPARTS[kind])
    match = candidates.find { |candidate| candidate.title.casecmp?(expected) }
    return match if match

    by_id = candidates.index_by(&:id)
    Array(Position::TRAINERS[position.id]).each do |trainer_id|
      return by_id[trainer_id] if by_id.key?(trainer_id)
    end

    nil
  end

  def training_trainer_titles
    trainer_ids = Array(Position::TRAINERS[slot.position_id])
    return [] if trainer_ids.empty?

    by_id = all_positions.index_by(&:id)
    trainer_ids.filter_map { |id| by_id[id]&.title }
  end

  def save
    @inherited_times = inherit_blank_partner_times
    unless valid?
      restore_inherited_times(@inherited_times)
      return false
    end

    Slot.transaction do
      partner.save!
      slot.trainer_slot = partner if mentee_pair?
      slot.save!
    end

    true
  ensure
    @inherited_times = nil
  end

  private

  def all_positions
    @all_positions ||= Position.ordered_by_title.select(:id, :title, :active).to_a
  end

  def slot_position
    all_positions.find { |position| position.id == slot.position_id }
  end

  def slot_kind(position)
    return unless position

    COUNTERPARTS.each_key.find { |word| position.title.match?(word_pattern(word)) }
  end

  def word_pattern(words)
    /\b(?:#{Array(words).map { |word| Regexp.escape(word) }.join("|")})\b/i
  end

  def mentee_pair?
    slot_kind(slot_position) == "Mentee"
  end

  def partner_in_list?
    partner_positions.any? { |position| position.id == partner.position_id }
  end

  def inherit_blank_partner_times
    %i[begins ends].select do |attr|
      next false unless partner.public_send(:"#{attr}_before_type_cast").blank?

      partner.public_send(:"#{attr}=", slot.public_send(attr))
      true
    end
  end

  def restore_inherited_times(attrs)
    attrs.each { |attr| partner.public_send(:"#{attr}=", nil) }
  end

  # Slot#valid? clears each record's errors, so pair checks run after it.
  def validate_pair
    slot.valid?
    partner.valid?
    drop_echoed_partner_errors
    reattribute_inherited_start_error
    validate_positions
    validate_start_times

    copy_record_errors(slot, SLOT_LABEL)
    copy_record_errors(partner, PARTNER_LABEL)
  end

  def drop_echoed_partner_errors
    echoed = [*SHARED_ATTRS, *@inherited_times]
    # Slot#begins_before_ends puts its error on :begins even when :ends was inherited.
    echoed << :begins if @inherited_times&.include?(:ends)
    echoed.each do |attr|
      partner.errors.delete(attr) if slot.errors[attr].any?
    end
  end

  # When the partner start came from the first slot, a start/end error belongs on the typed end.
  def reattribute_inherited_start_error
    return unless @inherited_times&.include?(:begins) && partner.errors[:begins].any?

    partner.errors.delete(:begins)
    partner.errors.add(:ends, "The end time must be after the start time copied from the other slot.")
  end

  def validate_positions
    if slot.position_id.present? && slot.errors[:position].empty? && slot.errors[:position_id].empty? &&
       slot_positions.none? { |position| position.id == slot.position_id }
      slot.errors.add(:position_id, "Pick a Training or Mentee position from the list.")
    end

    if partner.position_id.present? && partner.errors[:position].empty? && partner.errors[:position_id].empty? &&
       !partner_in_list?
      allowed = COUNTERPARTS[slot_kind(slot_position)] || COUNTERPARTS.values.join(" or ")
      partner.errors.add(:position_id, "Pick a #{allowed} position from the list.")
    end
  end

  def validate_start_times
    return if time_errors?(slot) || time_errors?(partner)

    if Array(Position::TRAINERS[slot.position_id]).include?(partner.position_id)
      return if Training::SessionList.trainer_slot_match?(slot, partner)

      partner.errors.add(:begins,
                         "The trainer slot must start no earlier than an hour before the training slot starts " \
                         "and no later than when the training slot ends.")
    elsif (partner.begins - slot.begins).abs > MAX_START_GAP
      partner.errors.add(:begins, "The two slots must start within 12 hours of each other.")
    end
  end

  def time_errors?(record)
    record.errors[:begins].any? || record.errors[:ends].any?
  end

  def copy_record_errors(record, label)
    record.errors.full_messages.each do |message|
      errors.add(:base, "#{label}: #{message}")
    end
  end
end
