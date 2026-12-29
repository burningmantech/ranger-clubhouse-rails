# frozen_string_literal: true

# Where one intake year's applicants stop: a Step per milestone, in pipeline
# order, worked out from the days SpigotFlowReport.execute returns.
class SpigotFlowFunnel
  # Dropped is a way out of the pipeline, not a step along it.
  STAGES = (SpigotFlowReport::STAGES - [:dropped]).freeze

  # The milestones whose next step is the applicant's own to take. Past these
  # they wait for a date on the calendar, which is no sign of trouble.
  STALL_STAGES = %i[created first_login photo_approved online_trained].freeze

  # previous is the count of the milestone above, nil for the first. waiting and
  # dropped list the people who got this far and no further; Imported has
  # neither, since an application without an account names no one, and no one
  # waits at the last milestone. typical_wait is in days.
  Step = Data.define(:stage, :reached, :previous, :waiting, :dropped, :typical_wait) do
    def change = reached - previous

    def share_of(whole) = (100.0 * reached / whole).round

    def stopped = waiting.to_a.size + dropped.to_a.size
  end

  # unrecorded lists the milestones no one reached though others went past them:
  # logins before 2019 and the online course before 2017 were never recorded.
  # They get no step, or the funnel would show everyone lost there.
  attr_reader :steps, :unrecorded

  # @param days [Array<Hash>] what SpigotFlowReport.execute returned
  def initialize(days)
    reached = STAGES.index_with { |stage| days.sum { |day| day[stage].to_a.size } }
    last = STAGES.rindex { |stage| reached[stage].positive? }.to_i
    @unrecorded = STAGES.first(last).select { |stage| reached[stage].zero? }
    @journeys = journeys(days)
    @applicant_ids = Person.where(id: @journeys.keys.pluck(:id), status: Person::APPLICANT_STATUSES).ids.to_set
    @stops = @journeys.group_by { |_person, dates| STAGES.reverse.find { |stage| dates.key?(stage) } }

    @steps = [nil, *(STAGES - @unrecorded)].each_cons(2).map do |before, stage|
      Step.new(stage:, reached: reached[stage], previous: reached[before], waiting: waiting_at(stage),
               dropped: dropped_at(stage), typical_wait: typical_wait(before, stage))
    end
  end

  # People who are still applicants and have a milestone left to reach.
  def waiting_count = steps.sum { |step| step.waiting.to_a.size }

  # The milestone most people got no further than, nil when no one has stopped.
  def worst
    step = steps.select { |candidate| STALL_STAGES.include?(candidate.stage) }.max_by(&:stopped)
    step if step&.stopped.to_i.positive?
  end

  private

  # person => {stage => day}, for everyone with an account.
  def journeys(days)
    days.each_with_object(Hash.new { |people, person| people[person] = {} }) do |day, people|
      SpigotFlowReport::STAGES.each do |stage|
        day[stage]&.each { |person| people[person][stage] = day[:day] if person[:id].present? }
      end
    end
  end

  # Not dropped is not enough: someone who became active without the last
  # milestone, or left before drops were recorded, is waiting for nothing.
  def waiting_at(stage)
    return if [STAGES.first, STAGES.last].include?(stage)

    stopped_at(stage) { |person, dates| !dates.key?(:dropped) && @applicant_ids.include?(person[:id]) }
  end

  def dropped_at(stage)
    stopped_at(stage) { |_person, dates| dates.key?(:dropped) } unless stage == STAGES.first
  end

  def stopped_at(stage, &)
    @stops.fetch(stage, []).select(&).map(&:first).sort_by { |person| person[:callsign].downcase }
  end

  # The median, as a whole day. Created has none: it carries the same date as
  # Imported. A photo carried over from an earlier year has no day to count
  # from, and someone who took the two milestones out of order did not wait.
  def typical_wait(before, stage)
    return if [STAGES.first, :created].include?(stage)

    waits = @journeys.values.filter_map do |dates|
      from, to = dates.values_at(before, stage)
      next if [from, to].intersect?([nil, SpigotFlowReport::PREVIOUS_YEAR_KEY])

      (to.to_date - from.to_date).to_i
    end.reject(&:negative?).sort
    waits[waits.size / 2]
  end
end
