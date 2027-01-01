# frozen_string_literal: true

module Scheduling
  # The filter[...] bar shared by Bulk Edit and Copy Slots: the choices it
  # offers and the slots it keeps. Done in Ruby, on a position's already loaded
  # slots, so time-of-day matching needs no raw SQL. Times use the stored wall
  # clock, matching how those pages render each slot's begins.
  module SlotFilter
    module_function

    # Distinct choices drawn from the whole set, so no filter can select an empty result.
    #
    # @param slots [Array<Slot>]
    # @return [Array(Array<String>, Array<Date>, Array<String>, Array<Time>)] descriptions, dates, times, start datetimes
    def options(slots)
      [
        slots.map(&:description).compact_blank.uniq.sort_by(&:downcase),
        slots.map { |slot| slot.begins.to_date }.uniq.sort,
        slots.map { |slot| slot.begins.strftime(DateTimeHelper::HOUR_MINS) }.uniq.sort,
        slots.map(&:begins).uniq.sort
      ]
    end

    # @param slots [Array<Slot>]
    # @param filter [Hash] blank values already dropped; :active is "active" or "inactive"
    # @return [Array<Slot>]
    def apply(slots, filter)
      slots = slots.select { |slot| slot.active == (filter[:active] == "active") } if filter[:active]
      slots = slots.select { |slot| slot.description == filter[:description] } if filter[:description]
      slots = slots.select { |slot| slot.begins.to_date.iso8601 == filter[:date] } if filter[:date]
      slots = slots.select { |slot| slot.begins.strftime(DateTimeHelper::HOUR_MINS) == filter[:time] } if filter[:time]
      slots = slots.select { |slot| slot.begins.iso8601 == filter[:datetime] } if filter[:datetime]
      slots
    end
  end
end
