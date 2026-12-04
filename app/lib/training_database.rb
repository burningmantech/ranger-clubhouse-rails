# frozen_string_literal: true

# Builds the training server's database and decides, each time its task starts,
# whether there is anything to build.
#
# The training server (RANGER_CLUBHOUSE_ENVIRONMENT=Training, with a Groundhog
# Day time) runs production's image on a redacted copy of production's database.
# Its migrate container runs `bin/rails deploy:training_db` in place of
# deploy:migrate, on every task launch:
#
# - The database was loaded from this deploy's dump already: nothing to do.
# - This deploy's dump is in S3 but the database is not marked for it (a load
#   that failed, or a rollback to this revision): load it. Production is not read.
# - Otherwise: copy production into a working database beside this one, take the
#   personal detail out, wind it back to the moment, save it to S3 and load it.
#
# A deploy is named by its stamp, TASK_UPDATED, which every deploy workflow
# writes into the task definition. One deploy, one stamp, one dump.
class TrainingDatabase
  # The row in ar_internal_metadata that names the stamp of the dump this
  # database was last loaded from.
  MARKER = "training_database_built_for"

  STAMP_VAR = "TASK_UPDATED"
  STAMP_PATTERN = /\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z\z/

  DUMP_PREFIX = "training/dumps/"

  # The tables the server runs on, which no dump holds and nothing here drops.
  QUEUE_TABLES = /\Asolid_/

  CLONE_VARS = %w[
    RANGER_DB_CLONE_FROM_HOST_NAME
    RANGER_DB_CLONE_FROM_DATABASE_NAME
    RANGER_DB_CLONE_FROM_USER_NAME
    RANGER_DB_CLONE_FROM_PASSWORD
  ].freeze
  CLONE_DATABASE_VAR = "RANGER_DB_CLONE_FROM_DATABASE_NAME"

  class << self
    # What the migrate container runs. Returns what it did.
    def deploy!
      refuse_unless_training_server!
      # A task killed part way through a build leaves an unredacted copy behind,
      # and nothing else would ever remove it.
      DatabaseDump.drop_database(working_database)

      found = marker
      action = decide(marker: found, stamp:) { dump_stored? }
      case action
      when :skip then say "Already built for #{stamp}"
      when :reload
        say "Loading the dump already made for #{stamp}"
        GroundHogDay.reload_training_database!
      when :build
        build!(GroundHogDay.parse_moment(ENV[GroundHogDay::ENVIRONMENT_VAR]))
        delete_other_dumps(keep: found)
      end
      action
    end

    # The block says whether this deploy's dump is already stored. It is asked
    # only when the marker does not settle it, so a restart with nothing to do
    # does not depend on S3 answering.
    #
    # @return [:skip, :reload, :build]
    def decide(marker:, stamp:)
      return :skip if marker.present? && marker == stamp

      yield ? :reload : :build
    end

    # Copy the clone source into a working database beside this one, redact it,
    # wind it back, save it and load it over this database. The working database
    # goes whether this finishes or not: until the redaction is done it holds
    # everything the source holds.
    def build!(moment)
      # First, not left to the reload at the end: by then the queue tables have
      # been emptied and a dump uploaded.
      refuse_a_real_database!
      source = DatabaseDump.clone_source_config
      target = DatabaseDump.primary_config
      refuse_the_clone_source!(source[:database])
      refuse_without_s3_in_production!
      refuse_a_newer_schema!(source)

      # Named once. The cleanup below must drop this database whatever has
      # become of the connection by then.
      name = working_database
      working = target.merge(database: name)
      dump = tmp(local_dump_name(moment))
      work = Pathname(Dir.mktmpdir("training-build-", tmp("").to_s))
      copy = work.join("clone.sql")
      plain = work.join("dump.sql")

      begin
        DatabaseDump.create_working_database(name)
        say "Copying #{source[:database]} into #{name}"
        File.write(copy, DatabaseDump::LOAD_FASTER)
        DatabaseDump.dump_without_logs(source, copy)
        DatabaseDump.append(copy, DatabaseDump::LOAD_DONE)
        DatabaseDump.load(working, from: copy)
        File.delete(copy)

        # Before the next step, which saves a few records through their
        # callbacks and so may queue a job.
        prepare_queue_tables(working, target, work.join("queue-tables.sql"))

        DatabaseDump.with_database(name) do
          say "Taking out the personal detail"
          RedactDatabase.execute
          say "Winding the database back to #{moment}"
          GroundHogDay.build(moment)
          GroundHogDay.train_actives(moment.year)
        end

        say "Writing #{dump}"
        DatabaseDump.dump(working, to: plain, ignore_tables: queue_tables(working))
        DatabaseDump.gzip(plain, to: dump)
        upload(dump) if bucket
      ensure
        DatabaseDump.drop_database(name)
        FileUtils.remove_entry(work)
      end

      GroundHogDay.reload_training_database!
    end

    # The file the reload loads. On a server that keeps its files in S3 that is
    # this deploy's dump, downloaded now; anywhere else, the one the build left
    # in tmp/. Raises before anything has been dropped.
    def dump_file(moment)
      refuse_without_s3_in_production!
      return download_dump if bucket

      file = tmp(local_dump_name(moment))
      raise DatabaseDump::Error, "The training database file #{file} is not there" unless File.exist?(file)

      file
    end

    # The reload drops every table of whatever database the server is connected
    # to. Until the dump came from S3, the only thing between the Groundhog Day
    # variable and a real database was a file that is never on a server's disk.
    #
    # Rails.env, not Current.is_development?: the label reads Development on any
    # server that has none.
    def refuse_a_real_database!
      unless Current.is_training? || Rails.env.development?
        raise DatabaseDump::Error, "This server is labelled #{Current.deployment}, not Training, " \
                                   "so its database is not reloaded"
      end

      refuse_the_clone_source!
    end

    def marker
      metadata = ActiveRecord::Base.connection_pool.internal_metadata
      metadata.table_exists? ? metadata[MARKER] : nil
    end

    def mark_loaded
      return unless bucket

      ActiveRecord::Base.connection_pool.internal_metadata[MARKER] = valid_stamp!
    end

    def stamp
      ENV[STAMP_VAR]
    end

    def dump_key(for_stamp = valid_stamp!)
      "#{DUMP_PREFIX}#{for_stamp}.sql.gz"
    end

    # Production's migrations this image has no file for. Ones older than the
    # image's oldest file are let through: a migration deleted from the
    # repository long ago is not a newer schema.
    def unknown_migrations(source_versions, file_versions)
      oldest = file_versions.map(&:to_i).min
      (source_versions.map(&:to_i) - file_versions.map(&:to_i)).select { it >= oldest }
    end

    private

    # No defaults. DatabaseDump.clone_source_config falls back to localhost and a
    # development password, which a server on AWS must never use quietly.
    def refuse_unless_training_server!
      missing = (CLONE_VARS + [GroundHogDay::ENVIRONMENT_VAR]).select { ENV[it].blank? }
      raise DatabaseDump::Error, "Not set: #{missing.join(', ')}" if missing.any?
      unless Current.is_training?
        raise DatabaseDump::Error, "This server is labelled #{Current.deployment}, not Training"
      end
      raise DatabaseDump::Error, "Active Storage is not on S3, so there is nowhere to keep the dump" unless bucket

      GroundHogDay.parse_moment(ENV[GroundHogDay::ENVIRONMENT_VAR])
      valid_stamp!
      refuse_the_clone_source!
    end

    def valid_stamp!
      return stamp if stamp.to_s.match?(STAMP_PATTERN)

      raise DatabaseDump::Error, "#{STAMP_VAR} is #{stamp.inspect}, which is not a deploy's stamp"
    end

    # By name, whatever the host: one server can be written more than one way
    # (localhost and 127.0.0.1 are the same machine). The reload goes by the
    # variable; a build by the source it resolved, defaults included, since a
    # copy read from the database it then replaces destroys the only thing it
    # could be rebuilt from.
    def refuse_the_clone_source!(source = ENV[CLONE_DATABASE_VAR])
      return if source.blank? || !source.to_s.casecmp?(DatabaseDump.primary_config[:database].to_s)

      raise DatabaseDump::Error, "This server is connected to #{source}, the database training is copied from " \
                                 "(#{CLONE_DATABASE_VAR}). Nothing is replaced there."
    end

    # Containers of one task do not share a disk, so a dump kept in tmp/ is not
    # there for the server that reloads it at 04:00.
    def refuse_without_s3_in_production!
      return if bucket || !Rails.env.production?

      raise DatabaseDump::Error, "A training database on a production-mode server needs Active Storage on S3"
    end

    # The redaction names its columns one by one. An image older than the schema
    # it is copying would carry a column it has never heard of across as it stands.
    def refuse_a_newer_schema!(source)
      files = ActiveRecord::Base.connection_pool.migration_context.migrations.map(&:version)
      unknown = unknown_migrations(DatabaseDump.migration_versions(source), files)
      return if unknown.empty?

      raise DatabaseDump::Error, "#{source[:database]} has migrations this image does not " \
                                 "(#{unknown.first(5).join(', ')}), so it is not copied by it"
    end

    # The queue and cable tables are left out of every dump and reload, because
    # the server is running on them, and nothing here drops one: a server whose
    # database has no queue tables does not start. A build makes the ones this
    # database lacks, as the copy has them, and empties them all. What they
    # held was queued for the database this build replaces.
    #
    # A table that is already here keeps its shape, so a migration that alters
    # one has to be applied to this database by hand.
    def prepare_queue_tables(working, target, definitions)
      connection = ActiveRecord::Base.connection
      missing = queue_tables(working) - connection.tables
      if missing.any?
        DatabaseDump.dump(working, to: definitions, tables: missing, no_data: true, add_drop_table: false)
        DatabaseDump.load(target, from: definitions)
      end

      connection.disable_referential_integrity do
        connection.tables.grep(QUEUE_TABLES).each { connection.truncate(it) }
      end
    end

    # In LIKE an underscore stands for any character, so the list is held to the
    # same pattern the reload keeps tables by.
    def queue_tables(config)
      DatabaseDump.tables_like(config, "solid_%").grep(QUEUE_TABLES)
    end

    def upload(file)
      Aws::S3::TransferManager.new(client: bucket.client).upload_file(file.to_s, bucket: bucket.name, key: dump_key)
    end

    def download_dump
      file = tmp(File.basename(dump_key))
      partial = "#{file}.part"
      bucket.client.get_object(bucket: bucket.name, key: dump_key, response_target: partial)
      File.rename(partial, file)
      file
    rescue Aws::Errors::ServiceError, Seahorse::Client::NetworkingError => e
      File.delete(partial) if partial && File.exist?(partial)
      raise DatabaseDump::Error, "#{dump_key} could not be downloaded (#{e.class.name.demodulize}). " \
                                 "Nothing was changed."
    end

    def dump_stored?
      bucket.object(dump_key).exists?
    end

    # Every dump but this deploy's and the one this database held before, which
    # is the one a rollback would load. With nothing to say which that is,
    # nothing is deleted.
    def delete_other_dumps(keep:)
      return if keep.blank?

      kept = [dump_key, dump_key(keep)]
      bucket.objects(prefix: DUMP_PREFIX).each { it.delete unless kept.include?(it.key) }
    rescue Aws::Errors::ServiceError, Seahorse::Client::NetworkingError => e
      # The database is built and loaded by now. Failing the task over a file
      # left behind would only keep the site down; the next build tries again.
      say "Older dumps were not removed (#{e.class.name.demodulize})"
    end

    def bucket
      service = ActiveStorage::Blob.service
      service.bucket if service.respond_to?(:bucket)
    end

    def working_database
      "#{DatabaseDump.primary_config[:database]}_build"
    end

    def local_dump_name(moment)
      bucket ? File.basename(dump_key) : GroundHogDay.training_database_dump_name(moment)
    end

    def tmp(name)
      Rails.root.join("tmp", name)
    end

    def say(message)
      # The migrate container's log is its only voice.
      puts message unless Rails.env.test?
    end
  end
end
