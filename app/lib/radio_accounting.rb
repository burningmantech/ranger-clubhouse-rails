# frozen_string_literal: true

# Radio checkout/collection accounting for the HQ window interface.
#
# Summarizes a person's currently checked-out radios against their event radio
# limit and radio group provisions so HqShiftDesk can decide what to give or
# collect.
module RadioAccounting
  module_function

  # shift_radios         - checked out radios that are NOT permanently assigned
  # event_radios         - checked out radios that ARE permanently assigned and
  #                        count against the event radio limit
  # granted_radios       - checked out radios that ARE permanently assigned and
  #                        come from a group the person has a radio group
  #                        provision for: outside the limit, never collected
  #                        as over it, still collected when the person is done
  # collect_at_shift_end - event radios above the event_radio_count limit, to be
  #                        collected at the end of the shift (0 when not over)
  Result = Struct.new(:shift_radios, :event_radios, :granted_radios, :collect_at_shift_end,
                      keyword_init: true)

  # Compute the radio checkout/collection accounting for a person.
  #
  # @param assets_checked_out [Enumerable] the person's currently checked-out
  #   PersonAsset rows (each responds to +asset+, whose +type+ and
  #   +shift_only+ are read — a radio that is not shift-only is an event radio)
  # @param event_radio_count [Integer] the event radio limit for the person
  # @param granted_group_ids [Array<Integer>] the radio asset groups the person
  #   holds a radio group provision for
  # @return [Result]
  def accounting(assets_checked_out, event_radio_count, granted_group_ids: [])
    radios = assets_checked_out.select { |row| row.asset.type == Asset::TYPE_RADIO }
    shift_radios = radios.count { |row| row.asset.shift_only }
    kept = radios.reject { |row| row.asset.shift_only }
    granted_radios = kept.count { |row| granted_group_ids.include?(row.asset.asset_group_id) }
    event_radios = kept.size - granted_radios

    collect_at_shift_end = event_radios > event_radio_count ? event_radios - event_radio_count : 0

    Result.new(
      shift_radios:,
      event_radios:,
      granted_radios:,
      collect_at_shift_end:
    )
  end
end
