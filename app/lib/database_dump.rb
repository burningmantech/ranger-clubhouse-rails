# frozen_string_literal: true

require "zlib"

# Copies databases about: dumping one to a file, loading a file into one, and
# creating or dropping the temporary databases the copies are built in.
#
# Every command is run as a list of arguments rather than a line of shell text,
# so a database name or file path can never be read as something to run. The
# password is handed over through the environment for the same reason.
class DatabaseDump
  class Error < StandardError; end

  # A database name may only be letters, digits, and the punctuation MySQL
  # allows unquoted. Anything else is refused rather than quoted, since the name
  # is going into a statement that cannot take a placeholder.
  NAME_PATTERN = /\A[A-Za-z0-9_$-]+\z/

  CHUNK_SIZE = 64 * 1024

  # The certificate bundle an RDS server is checked against (config/database.yml).
  RDS_BUNDLE = Rails.root.join("config/rds-global-bundle.pem").to_s

  # Everything a copy leaves out is a log or a message archive: they are the
  # largest tables by far, and a copy has no use for them. The sign-up history is
  # kept, because the schedule pages are built from it.
  KEPT_LOG_EVENTS = "event in ('person-slot-add', 'person-slot-remove')"

  # Turning the checks off while a whole database loads takes hours off it.
  LOAD_FASTER = <<~SQL
    SET @OLD_AUTOCOMMIT=@@AUTOCOMMIT, AUTOCOMMIT = 0;
    SET @OLD_UNIQUE_CHECKS=@@UNIQUE_CHECKS, UNIQUE_CHECKS = 0;
    SET @OLD_FOREIGN_KEY_CHECKS=@@FOREIGN_KEY_CHECKS, FOREIGN_KEY_CHECKS = 0;
  SQL

  LOAD_DONE = <<~SQL
    SET FOREIGN_KEY_CHECKS=@OLD_FOREIGN_KEY_CHECKS;
    SET UNIQUE_CHECKS=@OLD_UNIQUE_CHECKS;
    SET AUTOCOMMIT=@OLD_AUTOCOMMIT;
    COMMIT;
  SQL

  class << self
    # Where the application is connected right now.
    def primary_config
      ActiveRecord::Base.connection_db_config.configuration_hash
    end

    # The database a training copy is built from, named by the environment.
    def clone_source_config
      {
        host: ENV.fetch("RANGER_DB_CLONE_FROM_HOST_NAME", "localhost"),
        port: ENV.fetch("RANGER_DB_CLONE_FROM_PORT", "3306"),
        database: ENV.fetch("RANGER_DB_CLONE_FROM_DATABASE_NAME", "rangers-ghd"),
        username: ENV.fetch("RANGER_DB_CLONE_FROM_USER_NAME", "rangers"),
        password: ENV.fetch("RANGER_DB_CLONE_FROM_PASSWORD", "donothing")
      }.merge(clone_source_tls)
    end

    # A database to copy, minus the logs, plus the table definitions the logs need
    # to exist at all and the sign-up history.
    #
    # @param ignore_tables [Array<String>] more tables to leave out, definitions and all
    def dump_without_logs(config, file, ignore_tables: [])
      skipped = skipped_logs(config)
      dump(config, to: file, append: true, ignore_tables: skipped + ["action_logs"] + ignore_tables)
      dump(config, to: file, append: true, no_data: true, tables: skipped)
      dump(config, to: file, append: true, tables: ["action_logs"], where: KEPT_LOG_EVENTS)
    end

    # The migrations a database says it has run.
    def migration_versions(config)
      query(config, "SELECT version FROM schema_migrations")
    end

    # Write a database, or part of one, to a file.
    #
    # @param to [String] the file to write
    # @param append [Boolean] add to the file instead of replacing it
    # @param ignore_tables [Array<String>] tables to leave out entirely
    # @param tables [Array<String>] only these tables, instead of all of them
    # @param no_data [Boolean] the table definitions without their rows
    # @param where [String] only the rows matching this condition
    # @param add_drop_table [Boolean] drop each table before creating it. Without
    #   it, loading the file stops at a table that is already there
    def dump(config, to:, append: false, ignore_tables: [], tables: [], no_data: false, where: nil,
             add_drop_table: true)
      database = database_name(config)
      args = base_args("mysqldump", config)
      args.push(add_drop_table ? "--add-drop-table" : "--skip-add-drop-table",
                "--single-transaction", "--skip-add-locks", "--quick")
      args << "--no-data" if no_data
      args.concat(ignore_tables.map { |table| "--ignore-table=#{database}.#{table}" })
      args << "--where=#{where}" if where
      args << database
      args.concat(tables)

      run(args, config, out: [to.to_s, append ? "a" : "w"])
    end

    # Read a file of statements into a database.
    def load(config, from:)
      run(base_args("mysql", config) << database_name(config), config, in: from.to_s)
    end

    # Read a compressed file of statements into a database, without unpacking it
    # to disk first -- these files run to gigabytes.
    def load_gzip(config, from:)
      args = base_args("mysql", config) << database_name(config)

      begin
        IO.popen(environment(config), args, "wb") do |mysql|
          Zlib::GzipReader.open(from) do |file|
            while (chunk = file.read(CHUNK_SIZE))
              mysql.write(chunk)
            end
          end
        end
      rescue Zlib::Error, SystemCallError => e
        # Part of the file has already gone into the database by now, so the
        # database is half-loaded whatever happens next. Say so plainly.
        raise Error, "#{from} could not be read to the end (#{e.message}). " \
                     "The database is part-loaded and has to be reloaded from a good copy."
      end

      raise Error, "Loading #{from} failed (#{exit_description})" unless $?&.success?
    end

    # Compress a file, leaving the original alone. Written under another name
    # first: a compress that stops half way would otherwise leave something that
    # looks like a finished archive under the name everything else looks for.
    def gzip(source, to:)
      partial = "#{to}.part"
      Zlib::GzipWriter.open(partial) do |gz|
        File.open(source, "rb") { |file| IO.copy_stream(file, gz) }
      end
      File.rename(partial, to)
    rescue StandardError
      File.delete(partial) if File.exist?(partial)
      raise
    end

    # Add a few lines to a file already written.
    def append(file, text)
      File.write(file, text, mode: "a")
    end

    # The tables in a database whose names match a pattern. Used where a set of
    # tables cannot be named in advance, such as the per-year message archives a
    # copy taken before MergePersonMessageArchives ran still has.
    def tables_like(config, pattern)
      query(config, "SHOW TABLES LIKE '#{table_pattern(pattern)}'")
    end

    # The columns of the tables whose names match a pattern, each as
    # "table.column type" and sorted, so the order they were added in does not
    # count. Used to tell whether a table one database keeps from build to build
    # still has the columns the other has.
    def columns_like(config, pattern)
      query(config, "SELECT CONCAT(TABLE_NAME, '.', COLUMN_NAME, ' ', COLUMN_TYPE) FROM information_schema.COLUMNS " \
                    "WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME LIKE '#{table_pattern(pattern)}' ORDER BY 1")
    end

    def create_database(name)
      execute_on_server("CREATE DATABASE #{quote_name(name)}")
    end

    # Start the empty database a copy is built in. Refuses to use the database
    # the copy is being made from, which it would otherwise erase.
    def create_working_database(name)
      if name.to_s == primary_config[:database].to_s
        raise Error, "The working database (#{name}) cannot be the database it is built from"
      end

      drop_database(name)
      create_database(name)
      name
    end

    # Check that whoever is running this means to replace everything in the
    # database the application is connected to.
    def confirm_overwrite!(confirmation)
      target = primary_config[:database].to_s
      return true if confirmation.to_s == target

      raise Error, "This replaces everything in #{target}. " \
                   "Run it again with CONFIRM=#{target} if that is what you want."
    end

    def drop_database(name)
      execute_on_server("DROP DATABASE IF EXISTS #{quote_name(name)}")
    end

    # Point the application at another database for the duration of the block.
    # Used to redact and rebuild a copy through the usual models rather than by
    # writing statements by hand.
    def with_database(name)
      previous = ActiveRecord::Base.connection_db_config
      ActiveRecord::Base.establish_connection(primary_config.merge(database: database_name(database: name)))
      yield
    ensure
      ActiveRecord::Base.establish_connection(previous)
    end

    # The bundle a host's certificate is checked against, or nil for none: the
    # one RANGER_DB_SSL_CA names, else the RDS bundle for an RDS host. The same
    # rule as config/database.yml's production entry: change the two together.
    def ssl_ca_for(host)
      ENV["RANGER_DB_SSL_CA"].presence || (RDS_BUNDLE if host.to_s.downcase.end_with?(".rds.amazonaws.com"))
    end

    private

    # The connection is encrypted and checked the way the application's own is:
    # encrypted when the configuration says ssl, and held to the server's
    # certificate when it names a CA file. RDS refuses anything unencrypted.
    def base_args(command, config)
      args = [command, "-h", config[:host].to_s, "-u", config[:username].to_s]
      args.push("-P", config[:port].to_s) if config[:port].present?
      args << "--ssl" if config[:ssl]
      args.push("--ssl-ca=#{config[:sslca]}", "--ssl-verify-server-cert") if config[:sslca].present?
      args
    end

    # The clone source is reached the way config/database.yml reaches this
    # server's own database.
    def clone_source_tls
      ca = ssl_ca_for(ENV.fetch("RANGER_DB_CLONE_FROM_HOST_NAME", "localhost"))
      ca ? { ssl: true, sslca: ca } : {}
    end

    # A copy taken before MergePersonMessageArchives ran still keeps messages in a
    # table per year as well, so the prefix is matched rather than the one table
    # named. `log` only where a copy still has it: DropLog removed it from the
    # schema, and mysqldump stops at a table it is told to dump and cannot find.
    def skipped_logs(config)
      %w[legacy_log mail_log] + tables_like(config, "log") + tables_like(config, "person_message%")
    end

    # A pattern goes into a statement between quotes, so anything that is not
    # plainly a pattern is refused.
    def table_pattern(pattern)
      return pattern if pattern.match?(/\A[A-Za-z0-9_%]+\z/)

      raise Error, "#{pattern.inspect} is not a usable table pattern"
    end

    # One column of answers to a statement written here, never to one handed in.
    def query(config, statement)
      args = base_args("mysql", config)
      args.push("-N", "-B", "-e", statement, database_name(config))
      rows = IO.popen(environment(config), args, &:read)
      raise Error, "Asking #{config[:database]} failed (mysql #{exit_description})" unless $?&.success?

      rows.split("\n")
    end

    def environment(config)
      { "MYSQL_PWD" => config[:password].to_s }
    end

    def run(args, config, **redirects)
      begin
        pid = spawn(environment(config), *args, **redirects)
      rescue SystemCallError => e
        # Raised here rather than reported by the command itself when it is not
        # there, or the file it was told to write cannot be opened at all.
        raise Error, "#{args.first} could not be run: #{e.message}"
      end

      # A signal stops this process and not the command it started, and ECS
      # stops a task with one. A load left running would go on filling the
      # database behind the build that is emptying it (TrainingDatabase).
      waited = false
      begin
        Process.wait(pid)
        waited = true
      ensure
        stop(pid) unless waited
      end
      return if $?.success?

      raise Error, "#{args.first} failed (#{exit_description})"
    end

    def stop(pid)
      Process.kill("TERM", pid)
      Process.wait(pid)
    rescue Errno::ESRCH, Errno::ECHILD
      # It had already gone.
    end

    # What became of the last command, in words. A command stopped by a signal
    # has no exit code at all, which reads as a blank if simply printed.
    def exit_description
      status = $?
      return "no exit status" if status.nil?
      return "killed by signal #{status.termsig}" if status.signaled?

      "exited #{status.exitstatus}"
    end

    def database_name(config)
      name = config[:database].to_s
      raise Error, "#{name.inspect} is not a usable database name" unless name.match?(NAME_PATTERN)

      name
    end

    def quote_name(name)
      raise Error, "#{name.inspect} is not a usable database name" unless name.to_s.match?(NAME_PATTERN)

      "`#{name}`"
    end

    def execute_on_server(statement)
      ActiveRecord::Base.connection.execute(statement)
    end
  end
end
