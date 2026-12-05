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
# - Otherwise: copy production to the task's disk, load it into this database,
#   take the personal detail out, wind it back to the moment and save it to S3.
#
# The copy is built in the server's own database. The web container has not
# started by then, the deploy stops the training server before it rolls it, and
# the build waits until nothing else is connected before it drops a table.
# Until its redaction is done the database holds what production holds, so a
# build that fails or is stopped in between empties it. One killed before it
# could leaves no marker, and a launch that finds none empties the database
# before anything else, the wait included.
#
# A deploy is named by its stamp, TASK_UPDATED, which every deploy workflow
# writes into the task definition. One deploy, one stamp, one dump.
class TrainingDatabase
  # The row in ar_internal_metadata that names the stamp of the dump this
  # database holds: written last by a build and by a reload, and gone with the
  # tables as soon as either begins.
  MARKER = "training_database_built_for"

  STAMP_VAR = "TASK_UPDATED"
  STAMP_PATTERN = /\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z\z/

  DUMP_PREFIX = "training/dumps/"

  # The tables the server runs on, which no dump holds and nothing here drops.
  QUEUE_TABLES = /\Asolid_/

  # How long a build or a deploy's reload waits for every other connection to
  # this database to close, and how often it looks, in seconds. A stopped task's
  # server drains behind the load balancer for five minutes before ECS ends it.
  ALONE_WITHIN = 600
  ALONE_EVERY = 5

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

      found = marker
      # No marker is a build or a reload that did not finish. A build killed
      # part way leaves production's rows here as they came, and nothing after
      # this line is sure to run: the copy, the wait and S3 can each stop the
      # task first. So the tables go now, and not after the wait, whose refusal
      # would leave them where they are.
      if found.blank?
        say "No marker, so this database is emptied before anything else"
        GroundHogDay.drop_reloadable_tables
      end

      action = decide(marker: found, stamp:) { dump_stored? }
      case action
      when :skip then say "Already built for #{stamp}"
      when :reload
        say "Loading the dump already made for #{stamp}"
        # Here and not in the reload, which the 04:00 job runs inside the server.
        wait_until_alone!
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

    # Copy the clone source to disk, load it, take the personal detail out, wind
    # it back and save the result.
    #
    # A server loads the copy into this database itself. Nothing may be serving
    # it by then: a deploy stops the training server before it rolls it, and
    # the build waits until it is the only connection before it drops a table.
    #
    # A development machine loads it into a working database beside this one,
    # which the finished result then replaces. The database there is the
    # developer's, and a build that fails must leave it as it was.
    #
    # @return [Pathname] the dump it wrote
    def build!(moment)
      refuse_a_real_database!
      source = DatabaseDump.clone_source_config
      target = DatabaseDump.primary_config
      refuse_the_clone_source!(source[:database])
      refuse_without_s3_in_production!
      refuse_a_newer_schema!(source)
      # Before the copy, so a table that has to be altered by hand does not cost
      # a copy of the source on every try. It is also the first thing the
      # command-line client asks this database's own server, while a failure
      # there still loses nothing. Not on a development machine, whose queue
      # tables its own migrations made: the source says nothing about them.
      refuse_changed_queue_tables!(source, target) if in_place?

      dump = tmp(local_dump_name(moment))
      work = Pathname(Dir.mktmpdir("training-build-", tmp("").to_s))
      copy = work.join("clone.sql")
      plain = work.join("dump.sql")

      begin
        # Without the queue tables: loading them would drop the ones this
        # database's server runs on.
        queue = queue_tables(source)
        say "Copying #{source[:database]}"
        File.write(copy, DatabaseDump::LOAD_FASTER)
        DatabaseDump.dump_without_logs(source, copy, ignore_tables: queue)
        DatabaseDump.append(copy, DatabaseDump::LOAD_DONE)

        wait_until_alone! if in_place?
        # Before the redaction, which saves a few records through their
        # callbacks and so may queue a job.
        make_missing_queue_tables(source, target, queue, work.join("queue-tables.sql"))

        if in_place?
          build_here(target, copy, plain, dump, moment)
        else
          build_beside(target, copy, plain, dump, moment)
        end
      ensure
        FileUtils.remove_entry(work)
      end

      dump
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

    # A development machine builds beside its database (build!). Everywhere else
    # a build is refused unless the server is labelled Training, and is made in
    # the database itself.
    def in_place?
      !Rails.env.development?
    end

    # From its first drop until the redaction is done this database holds
    # everything the source holds, so a build that stops in between empties it
    # again. An ensure and not a rescue: ECS stops a task with a signal, which is
    # not a StandardError. A statement the signal interrupts takes its connection
    # with it, and Rails opens another for the drop.
    #
    # ECS gives a stopped task 30 seconds, and a drop waits for whatever the
    # stopped load had not committed. A task killed before the drop is through,
    # or killed outright, leaves a database with no marker, which the next launch
    # empties before anything else (deploy!).
    #
    # Once the copy is redacted nothing more is dropped: a dump or an upload that
    # fails leaves a database with nothing to hide in it, and no marker.
    def build_here(target, copy, plain, dump, moment)
      redacted = false
      begin
        GroundHogDay.drop_reloadable_tables
        say "Loading the copy into #{target[:database]}"
        DatabaseDump.load(target, from: copy)
        File.delete(copy)
        redact_and_wind_back(moment)
        redacted = true
      ensure
        GroundHogDay.drop_reloadable_tables unless redacted
      end

      RedactDatabase.empty_queue_tables
      save(target, plain, dump)
      # Last, as the reload writes it: a marked database is one whose dump is stored.
      mark_loaded
    end

    # The working database goes whether this finishes or not: until the
    # redaction is done it holds everything the source holds.
    def build_beside(target, copy, plain, dump, moment)
      name = working_database
      working = target.merge(database: name)
      begin
        DatabaseDump.create_working_database(name)
        say "Loading the copy into #{name}"
        DatabaseDump.load(working, from: copy)
        File.delete(copy)
        DatabaseDump.with_database(name) { redact_and_wind_back(moment) }
        RedactDatabase.empty_queue_tables
        save(working, plain, dump)
      ensure
        DatabaseDump.drop_database(name)
      end

      GroundHogDay.reload_training_database!
    end

    def redact_and_wind_back(moment)
      say "Taking out the personal detail"
      RedactDatabase.execute
      say "Winding the database back to #{moment}"
      GroundHogDay.build(moment)
      GroundHogDay.train_actives(moment.year)
    end

    # The redacted copy, written to disk and to S3. `config` is where it is.
    def save(config, plain, dump)
      say "Writing #{dump}"
      DatabaseDump.dump(config, to: plain, ignore_tables: queue_tables(config))
      DatabaseDump.gzip(plain, to: dump)
      upload(dump) if bucket
    end

    # A build and a deploy's reload drop every table, so no server may still be
    # running on this database. The deploy stops the training server first, but
    # ECS reports it stopped minutes before its process ends, and this container
    # cannot ask ECS about tasks. It can ask the database who else is connected.
    #
    # The refusal lists what is left, so a person can tell a server that is still
    # running from a connection whose client died without closing it.
    def wait_until_alone!(within: ALONE_WITHIN, every: ALONE_EVERY)
      waited = 0
      until (others = other_sessions).empty?
        if waited >= within
          raise DatabaseDump::Error,
                "#{DatabaseDump.primary_config[:database]} still has other connections after #{within} seconds, " \
                "so it is not replaced. Each as id, host, command and seconds in that state: " \
                "#{others.map { it.join(' ') }.join('; ')}"
        end

        say "Waiting for #{others.size} other #{'connection'.pluralize(others.size)} to close" if waited.zero?
        sleep every
        waited += every
      end
    end

    # Every other connection this login has to this database. A login without
    # the PROCESS privilege is shown its own threads only, which are the ones
    # that matter: every training task signs in with this login.
    #
    # A statement, where the rest of this class goes through ActiveRecord: the
    # server's thread list is not a table of the application's, and nothing but
    # CONNECTION_ID() names the connection that is asking.
    #
    # Never from the query cache, which is on wherever the Rails executor wraps
    # the caller: the wait asks the same thing until the answer changes.
    def other_sessions
      ActiveRecord::Base.uncached do
        ActiveRecord::Base.connection.select_rows(
          "SELECT ID, HOST, COMMAND, TIME FROM information_schema.PROCESSLIST " \
          "WHERE DB = DATABASE() AND ID <> CONNECTION_ID()"
        )
      end
    end

    # The queue and cable tables are left out of every copy, dump and reload,
    # because the server runs on them, and nothing here drops one: a server
    # whose database has no queue tables does not start. A build makes the ones
    # this database lacks, shaped as the source's, and empties them all once the
    # copy is redacted: what they held was queued for the database this build
    # replaces, or by the build's own saves.
    #
    # A table that is already here keeps its shape, so a migration that alters
    # one has to be applied to this database by hand. Until it is, the build
    # refuses: the server would start on a table its code does not fit, and
    # nothing in the build's log would say why.
    def refuse_changed_queue_tables!(source, target)
      theirs, ours = [source, target].map { queue_columns(it) }
      changed = (ours.keys & theirs.keys).reject { ours[it] == theirs[it] }
      return if changed.empty?

      raise DatabaseDump::Error, "#{target[:database]} keeps queue tables whose columns are no longer " \
                                 "#{source[:database]}'s: #{changed.join(', ')}. A queue table is never " \
                                 "dropped here, so alter them by hand first."
    end

    # Each queue table's columns, as DatabaseDump.columns_like words them.
    def queue_columns(config)
      DatabaseDump.columns_like(config, "solid_%").grep(QUEUE_TABLES).group_by { it[/\A[^.]+/] }
    end

    def make_missing_queue_tables(source, target, queue, definitions)
      missing = queue - ActiveRecord::Base.connection.tables
      return if missing.empty?

      DatabaseDump.dump(source, to: definitions, tables: missing, no_data: true, add_drop_table: false)
      DatabaseDump.load(target, from: definitions)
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
