# frozen_string_literal: true

namespace :clubhouse do
  desc "Delete stored settings the Clubhouse no longer defines"
  task purge_settings: :environment do
    names = Setting.purge_undefined!
    if names.empty?
      puts "Every stored setting is still in use."
    else
      names.each { |name| puts "Deleted #{name}" }
      puts "Deleted #{names.size} #{'setting'.pluralize(names.size)}."
    end
  end

  desc "Delete the badge export archives for a year (defaults to this year)"
  task :delete_bmid_exports, [:year] => :environment do |_task, args|
    year = (args[:year] || Current.year).to_i
    count = BmidExport.delete_all_for_year(year)
    puts "Deleted #{count} badge #{'export'.pluralize(count)} from #{year}."
  end

  desc "Delete every badge export archive, for cleanup once the event is over"
  task delete_bmid_exports_post_event: :environment do
    count = BmidExport.delete_all_for_post_event
    puts "Deleted #{count} badge #{'export'.pluralize(count)}."
  end

  desc "Development only: put the tickets and provisions claimed in a year (defaults to this year) back to unclaimed"
  task :reset_claims, [:year] => :environment do |_task, args|
    abort "This task runs only in development. Nothing was changed." unless Rails.env.local?

    year = Integer(args[:year] || Current.year)

    # The documents claimed in those years, from the change log. A logged status is a lone value,
    # [old, new] or, in the oldest rows, ["status", old, new].
    claimed_ids = lambda do |first, last|
      logs = AccessDocumentChange.all.where_years(:created_at, first, last).where_like(:changes, '%"claimed"%')
      logs.filter_map do |log|
        status = log.changes.is_a?(Hash) ? log.changes["status"] : log.changes.assoc("status")
        log.record_id if Array(status).last == AccessDocument::CLAIMED
      end
    end

    reset = lambda do |records, status|
      records.each do |record|
        record.status = status
        record.audit_reason = "claims from #{year} reset"
        record.save!(validate: false)
      end.size
    end

    # Development logs every query to STDOUT.
    documents, provisions = Rails.logger.silence do
      # A document claimed again in a later year was used in that one.
      ids = claimed_ids.call(year, year) - claimed_ids.call(year + 1, Current.year)
      claimed = AccessDocument.where(id: ids, status: [AccessDocument::CLAIMED, AccessDocument::SUBMITTED, AccessDocument::USED])

      # Only the member's own claim and the post-event cleanup fill in consumed_year.
      consumed = Provision.where(status: [Provision::CLAIMED, Provision::SUBMITTED, Provision::USED])
      consumed = consumed.where(consumed_year: year).or(consumed.where(consumed_year: nil).where_year(:updated_at, year))

      ApplicationRecord.transaction do
        [reset.call(claimed, AccessDocument::QUALIFIED), reset.call(consumed, Provision::AVAILABLE)]
      end
    end

    puts "Claimed in #{year}: #{documents} access #{'document'.pluralize(documents)} put back to qualified " \
         "(LSD items to claimed, where they start), #{provisions} #{'provision'.pluralize(provisions)} to available."
  end
end

# Shared pieces for the tasks that copy the database about.
module ClubhouseDatabaseTasks
  module_function

  # Six in the evening on the Saturday of last year's burn.
  def last_burn_night
    labor_day = EventDate.first_monday_of_september(Time.zone.today.year - 1)
    (labor_day - 2.days).change(hour: 18)
  end

  def source_config
    DatabaseDump.primary_config
  end

  def announce(message)
    puts message
  end

  # Said out loud when a run stops part way through. Until the personal detail
  # has been taken out, the working database is a copy of the real one, and
  # no one would otherwise know it had been left behind.
  def leftover_warning(working, source)
    "The working database #{working} was left in place. Until this finishes it holds " \
      "everything #{source[:database]} holds, so delete it or run this again."
  end
end

namespace :clubhouse do
  desc "Build a redacted copy of this database and write it to a file"
  task redact_db: :environment do
    working = ENV.fetch("TEMPDB", "rangers_redacted_temp")
    dump_file = ENV.fetch("DUMPFILE", "rangers-redacted-#{Time.zone.today.strftime('%Y-%m-%d')}.sql")
    super_redact = ENV["SUPER_REDACT"].present?
    source = ClubhouseDatabaseTasks.source_config
    copy = File.join(File.dirname(dump_file), "redact-clone-dump.sql")

    begin
      DatabaseDump.create_working_database(working)
      ClubhouseDatabaseTasks.announce("Copying #{source[:database]} into #{working}")
      File.delete(copy) if File.exist?(copy)
      DatabaseDump.dump_without_logs(source, copy)
      DatabaseDump.load(source.merge(database: working), from: copy)
      File.delete(copy)

      ClubhouseDatabaseTasks.announce("Taking out the personal detail")
      DatabaseDump.with_database(working) { RedactDatabase.execute(super_redact:) }

      ClubhouseDatabaseTasks.announce("Writing #{dump_file}")
      DatabaseDump.dump(source.merge(database: working), to: dump_file)
      DatabaseDump.drop_database(working)
      ClubhouseDatabaseTasks.announce("Done. #{dump_file} holds a redacted copy.")
    rescue DatabaseDump::Error => e
      abort "#{e.message}\n#{ClubhouseDatabaseTasks.leftover_warning(working, source)}"
    rescue StandardError
      warn ClubhouseDatabaseTasks.leftover_warning(working, source)
      raise
    end
  end

  desc "Build a training copy of this database, held at one moment during the event"
  task groundhog_day: :environment do
    working = ENV.fetch("TEMPDB", "rangers_ghd")
    source = ClubhouseDatabaseTasks.source_config

    begin
      moment = if ENV["GHD_DAY"].present?
                 GroundHogDay.parse_moment(ENV["GHD_DAY"])
               else
                 ClubhouseDatabaseTasks.last_burn_night
               end
      dump_file = ENV.fetch("DUMPFILE", "rangers-ghd-#{moment.strftime('%Y-%m-%d')}.sql")
      copy = File.join(File.dirname(dump_file), "ghd-clone-dump.sql")

      DatabaseDump.create_working_database(working)
      ClubhouseDatabaseTasks.announce("Copying #{source[:database]} into #{working} for #{moment}")
      File.delete(copy) if File.exist?(copy)
      DatabaseDump.dump_without_logs(source, copy)
      DatabaseDump.load(source.merge(database: working), from: copy)
      File.delete(copy)

      DatabaseDump.with_database(working) do
        if ENV["NO_REDACT"].present?
          ClubhouseDatabaseTasks.announce("Leaving the personal detail in place")
        else
          ClubhouseDatabaseTasks.announce("Taking out the personal detail")
          RedactDatabase.execute
        end

        ClubhouseDatabaseTasks.announce("Winding the database back to #{moment}")
        GroundHogDay.build(moment)
      end

      ClubhouseDatabaseTasks.announce("Writing #{dump_file}")
      DatabaseDump.dump(source.merge(database: working), to: dump_file)
      DatabaseDump.drop_database(working)
      ClubhouseDatabaseTasks.announce("Done. #{dump_file} holds a training copy.")
    rescue DatabaseDump::Error => e
      abort "#{e.message}\n#{ClubhouseDatabaseTasks.leftover_warning(working, source)}"
    rescue StandardError
      warn ClubhouseDatabaseTasks.leftover_warning(working, source)
      raise
    end
  end

  desc "Replace this database with a training copy built from the clone source"
  task create_training_db: :environment do
    moment = ENV[GroundHogDay::ENVIRONMENT_VAR]
    abort "#{GroundHogDay::ENVIRONMENT_VAR} is not set, so there is no moment to hold at." if moment.blank?

    DatabaseDump.confirm_overwrite!(ENV["CONFIRM"])
    # On a development machine the copy is built in a working database beside
    # this one, which is replaced only by the finished, redacted result. Anywhere
    # else it is built in this database itself (TrainingDatabase.build!).
    file = TrainingDatabase.build!(GroundHogDay.parse_moment(moment))
    puts "Done. This is a training database. Its dump is #{file}."
  rescue DatabaseDump::Error => e
    abort e.message
  end

  desc "Put the training database back to the start of the day"
  task reload_training_db: :environment do
    DatabaseDump.confirm_overwrite!(ENV["CONFIRM"])
    file = GroundHogDay.reload_training_database!
    puts "Reloaded from #{file}. The cycle of time begins again."
  rescue DatabaseDump::Error => e
    abort e.message
  end
end
