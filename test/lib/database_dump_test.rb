# frozen_string_literal: true

require "test_helper"

# Nothing here runs mysqldump or mysql. What is checked is the refusals, which
# are the only things standing between a copy and the database it is made from.
class DatabaseDumpTest < ActiveSupport::TestCase
  include EnvTestHelper
  include TrainingDatabaseTestHelper

  teardown { restore_training_stand_ins }

  # The training server's build leaves the queue tables out of its copy:
  # loading them would drop the ones the server it builds for runs on.
  test "a copy without the logs can leave more tables out, definitions and all" do
    dumps = []
    stand_in(DatabaseDump, :tables_like) { |_config, _pattern| [] }
    stand_in(DatabaseDump, :dump) { |_config, **options| dumps << options }

    DatabaseDump.dump_without_logs({}, "copy.sql", ignore_tables: %w[solid_queue_jobs])

    assert_equal %w[legacy_log mail_log action_logs solid_queue_jobs], dumps.first[:ignore_tables]
    assert_equal [%w[legacy_log mail_log], %w[action_logs]], dumps.drop(1).pluck(:tables)
  end

  # The pattern goes into a statement between quotes.
  test "a table pattern that is not a pattern is refused" do
    ["solid_%' OR 1=1 -- ", "solid %", ""].each do |pattern|
      assert_raises(DatabaseDump::Error, "#{pattern.inspect} should be refused") { DatabaseDump.tables_like({}, pattern) }
      assert_raises(DatabaseDump::Error, "#{pattern.inspect} should be refused") { DatabaseDump.columns_like({}, pattern) }
    end
  end

  # ECS stops a task with a signal, which reaches this process and not the
  # command it started. A load left running would go on filling the database
  # behind the build that is emptying it.
  test "a command is stopped with the process that is waiting for it" do
    pid_file = Rails.root.join("tmp", "database-dump-run-#{Process.pid}.pid")
    waiting = Thread.new do
      DatabaseDump.send(:run, ["sh", "-c", 'echo $$ > "$0"; exec sleep 30', pid_file.to_s], {})
    end
    waiting.report_on_exception = false
    100.times { pid_file.size? ? break : sleep(0.05) }
    command = pid_file.read.to_i

    waiting.raise(SignalException, "SIGTERM")

    assert_raises(SignalException) { waiting.join }
    assert_raises(Errno::ESRCH) { Process.kill(0, command) }
  ensure
    FileUtils.rm_f(pid_file)
  end

  test "a command that fails, or is not there to run, is an error that says so" do
    assert_nil DatabaseDump.send(:run, ["true"], {})
    assert_match "false failed (exited 1)", assert_raises(DatabaseDump::Error) { DatabaseDump.send(:run, ["false"], {}) }.message
    assert_match "could not be run", assert_raises(DatabaseDump::Error) { DatabaseDump.send(:run, ["no-such-command-here"], {}) }.message
  end

  test "the working database cannot be the database it is built from" do
    error = assert_raises(DatabaseDump::Error) do
      DatabaseDump.create_working_database(DatabaseDump.primary_config[:database])
    end

    assert_match "cannot be the database it is built from", error.message
  end

  test "replacing this database has to be asked for by name" do
    target = DatabaseDump.primary_config[:database].to_s

    error = assert_raises(DatabaseDump::Error) { DatabaseDump.confirm_overwrite!("something else") }

    assert_match target, error.message
    assert DatabaseDump.confirm_overwrite!(target)
  end

  # The name goes into a statement that cannot take a placeholder, so anything
  # that is not plainly a name is refused rather than quoted.
  test "a database name that is not a name is refused" do
    ["rangers; drop database rangers", "rangers`", "with space", ""].each do |name|
      assert_raises(DatabaseDump::Error, "#{name.inspect} should be refused") do
        DatabaseDump.drop_database(name)
      end
    end
  end

  test "the clone source is read from the environment" do
    with_env("RANGER_DB_CLONE_FROM_DATABASE_NAME" => "somewhere_else") do
      assert_equal "somewhere_else", DatabaseDump.clone_source_config[:database]
    end
  end

  # RDS refuses a connection that is not encrypted, and the command-line tools
  # do not read config/database.yml.
  test "the tools connect the way the configuration says to" do
    plain = { host: "db", username: "me", database: "rangers" }

    assert_equal %w[mysql -h db -u me], DatabaseDump.send(:base_args, "mysql", plain)
    assert_equal %w[mysql -h db -u me --ssl], DatabaseDump.send(:base_args, "mysql", plain.merge(ssl: true))
    assert_equal %w[mysqldump -h db -u me --ssl --ssl-ca=/ca.pem --ssl-verify-server-cert],
                 DatabaseDump.send(:base_args, "mysqldump", plain.merge(ssl: true, sslca: "/ca.pem"))
  end

  test "the clone source is held to the same certificate as this server's own database" do
    rds = "source.abc123.us-west-2.rds.amazonaws.com"

    with_env("RANGER_DB_SSL_CA" => nil, "RANGER_DB_CLONE_FROM_HOST_NAME" => "db") do
      assert_not DatabaseDump.clone_source_config.key?(:sslca)
    end
    # An RDS source is checked against the tracked bundle, as config/database.yml checks an RDS host.
    [rds, rds.upcase].each do |host|
      with_env("RANGER_DB_SSL_CA" => nil, "RANGER_DB_CLONE_FROM_HOST_NAME" => host) do
        assert_equal({ ssl: true, sslca: DatabaseDump::RDS_BUNDLE }, DatabaseDump.clone_source_config.slice(:ssl, :sslca), host)
        assert File.exist?(DatabaseDump::RDS_BUNDLE)
      end
    end
    ["db", rds].each do |host|
      with_env("RANGER_DB_SSL_CA" => "/ca.pem", "RANGER_DB_CLONE_FROM_HOST_NAME" => host) do
        assert_equal({ ssl: true, sslca: "/ca.pem" }, DatabaseDump.clone_source_config.slice(:ssl, :sslca))
      end
    end
  end
end
