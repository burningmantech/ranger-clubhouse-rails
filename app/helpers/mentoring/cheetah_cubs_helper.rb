# frozen_string_literal: true

# Presentation for /mentoring/cheetah-cubs: how a shift is named, what its
# card says is left to do, and who a Cub's Cheetah select offers.
module Mentoring::CheetahCubsHelper
  # A Cheetah Cub shift is named by its time: the slots share one description.
  def cheetah_cub_shift_time(slot) = datetime_format(slot.begins, slot.ends, tz: slot.timezone)

  # When the Cheetah shifts someone signed up for run. Two shifts at one time
  # are said once.
  def cheetah_shift_times(slots)
    safe_join(slots.uniq { |slot| [slot.begins, slot.ends] }.map { |slot| cheetah_cub_shift_time(slot) }, " and ")
  end

  # Why a Cub with a saved pass has no Graduate button, as the card's foot
  # says it; nil when they can be graduated, have been, or have not passed.
  def cheetah_cub_graduate_note(shift, cub)
    callsign = cub.person.callsign
    case shift.graduate_blocker(cub)
    when :status
      if cub.person.status == Person::ACTIVE
        "Passed. #{callsign} is already active, so there is no one to graduate."
      else
        "Passed. Graduate restores a retired Ranger, and #{callsign} is #{cub.person.status}. Change the status " \
          "on their Edit Status page."
      end
    when :other_year then "Passed. Graduating happens in the year of the shift."
    when :not_started then "Passed. Graduate is offered once this shift has started."
    end
  end

  def cheetah_cub_callsigns(people, blank:) = people.any? ? people.map(&:callsign).to_sentence : blank

  # What is left to do on a shift, as the index card's chips.
  def cheetah_cub_chips(shift)
    need = shift.need_cheetah.size
    ready = shift.ready.size
    graduated = shift.graduated.size
    [
      (ui_badge("#{need} #{need == 1 ? "needs" : "need"} a Cheetah", :warning, icon: "user-clock", icon_type: :solid) if need.positive?),
      (ui_badge("#{ready} ready to graduate", :success, icon: "graduation-cap", icon_type: :solid) if ready.positive?),
      (ui_badge("#{graduated} graduated", :secondary, icon: "circle-check", icon_type: :solid) if graduated.positive?)
    ].compact
  end

  # A Cub's Cheetah select: the Cheetahs signed up beside this shift, then
  # everyone else holding the position, then the Cheetah already stored should
  # they hold it no longer. Never the Cub themself.
  def cheetah_cub_mentor_choices(shift, cub, pool, selected)
    on_shift = shift.cheetahs.reject { |cheetah| cheetah.id == cub.person.id }.map { |cheetah| [cheetah.callsign, cheetah.id] }
    listed = on_shift.to_set(&:last) << cub.person.id
    others = pool.reject { |person| listed.include?(person.id) }.map { |person| [person.callsign, person.id] }
    listed.merge(others.map(&:last))
    former = cub.mentor_id && !listed.include?(cub.mentor_id) ? [[person_display_name(cub.mentor, cub.mentor_id), cub.mentor_id]] : []

    mentor_choices([["Cheetahs on This Shift", on_shift], ["Other Cheetahs", others], ["No Longer a Cheetah", former]],
                   selected)
  end

  # "Recorded 2 Cheetah Cubs and cleared 1."
  def cheetah_cub_saved_message(result)
    parts = []
    parts << "recorded #{pluralize(result.saved_count, "Cheetah Cub")}" if result.saved_count.positive?
    parts << "cleared #{result.cleared_count}" if result.cleared_count.positive?
    parts.any? ? "#{parts.to_sentence.upcase_first}." : "Nothing had changed, so nothing was recorded."
  end
end
