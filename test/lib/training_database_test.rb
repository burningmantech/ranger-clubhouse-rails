# frozen_string_literal: true

require "test_helper"

# Nothing here copies, drops or loads a database (TrainingDatabaseTestHelper).
class TrainingDatabaseTest < ActiveSupport::TestCase
  include EnvTestHelper
  include TrainingDatabaseTestHelper

  OLDER = "2026-11-20T01:00:00Z"
  OLDEST = "2026-10-01T00:00:00Z"
  MOMENT = "2025-08-30 18:00"
  # What S3 answers for an object that is not there.
  MISSING = { status_code: 404, headers: {}, body: "" }.freeze

  setup { @calls = [] }
  teardown { restore_training_stand_ins }

  test "a database built for this deploy is left alone, and one that is not is reloaded or built" do
    assert_equal :skip, TrainingDatabase.decide(marker: "now", stamp: "now") { flunk "S3 was asked for nothing" }
    assert_equal :reload, TrainingDatabase.decide(marker: OLDER, stamp: "now") { true }
    assert_equal :reload, TrainingDatabase.decide(marker: nil, stamp: "now") { true }
    assert_equal :build, TrainingDatabase.decide(marker: OLDER, stamp: "now") { false }
    assert_equal :build, TrainingDatabase.decide(marker: nil, stamp: "now") { false }
  end

  # An older image redacts by a list that does not know the newer columns.
  test "a migration production has run and this image has no file for is noticed" do
    files = [20260101000000, 20260201000000]

    assert_empty TrainingDatabase.unknown_migrations(%w[20260101000000 20260201000000], files)
    assert_equal [20260301000000], TrainingDatabase.unknown_migrations(%w[20260101000000 20260301000000], files)
    # Merged late with an early date: still one this image has never seen.
    assert_equal [20260115000000], TrainingDatabase.unknown_migrations(%w[20260115000000], files)
    # Deleted from the repository long ago: not a newer schema.
    assert_empty TrainingDatabase.unknown_migrations(%w[20250101000000 20260101000000], files)
  end

  test "the deploy task refuses anywhere but a complete training server" do
    use_stubbed_s3
    stand_in_for_the_database

    { "RANGER_CLUBHOUSE_ENVIRONMENT" => "Staging",
      "RANGER_DB_CLONE_FROM_PASSWORD" => "",
      GroundHogDay::ENVIRONMENT_VAR => "not a day",
      TrainingDatabase::STAMP_VAR => "yesterday",
      "RANGER_DB_CLONE_FROM_DATABASE_NAME" => this_database.upcase }.each do |name, value|
      with_env(training_server.merge(name => value)) do
        assert_raises(DatabaseDump::Error, "#{name}=#{value.inspect} should be refused") { TrainingDatabase.deploy! }
      end
    end
    assert_empty @calls
  end

  test "the deploy task refuses a server that keeps its files on disk" do
    with_env(training_server) do
      error = assert_raises(DatabaseDump::Error) { TrainingDatabase.deploy! }

      assert_match "not on S3", error.message
    end
  end

  # A restart with nothing to do must not depend on S3 answering.
  test "a database already built for this deploy is not touched, and S3 is not asked" do
    use_stubbed_s3(head_object: "ServiceUnavailable")
    stand_in_for_the_database
    stand_in_for_the_marker(training_stamp)

    with_env(training_server) { assert_equal :skip, TrainingDatabase.deploy! }

    assert_equal [:drop_working], @calls
    assert_empty s3_requests(:head_object)
  end

  # A retry after a failed load, or a rollback to this revision.
  test "a dump already made for this deploy is loaded without copying production" do
    use_stubbed_s3(get_object: { body: "the dump" })
    stand_in_for_the_database
    stand_in_for_the_marker(OLDER)
    stand_in_for_the_build

    with_env(training_server) { assert_equal :reload, TrainingDatabase.deploy! }

    assert_equal %i[drop_working drop_tables load], @calls
    assert_equal training_stamp, training_marker
  end

  test "with no dump for this deploy the database is built, and only the dump it replaced is kept" do
    use_stubbed_s3(head_object: MISSING, list_objects_v2: { contents: dumps(OLDER, training_stamp, OLDEST) })
    stand_in_for_the_database
    stand_in_for_the_marker(OLDER)
    stand_in_for_the_build

    with_env(training_server) { assert_equal :build, TrainingDatabase.deploy! }

    assert_equal %i[drop_working build], @calls
    assert_equal [TrainingDatabase.dump_key(OLDEST)], s3_requests(:delete_object).pluck(:key)
  end

  # After a load that failed half way there is no saying which dump a rollback needs.
  test "a build that found no marker deletes nothing" do
    use_stubbed_s3(head_object: MISSING, list_objects_v2: { contents: dumps(OLDER) })
    stand_in_for_the_database
    stand_in_for_the_marker(nil)
    stand_in_for_the_build

    with_env(training_server) { TrainingDatabase.deploy! }

    assert_empty s3_requests(:delete_object)
  end

  # The database is built and loaded by then. A file left behind is not worth the site.
  test "an old dump that cannot be deleted does not fail the deploy" do
    use_stubbed_s3(head_object: MISSING, list_objects_v2: { contents: dumps(OLDEST) }, delete_object: "AccessDenied")
    stand_in_for_the_database
    stand_in_for_the_marker(OLDER)
    stand_in_for_the_build

    with_env(training_server) { assert_equal :build, TrainingDatabase.deploy! }
  end

  test "a build copies, redacts, saves and only then replaces this database" do
    use_stubbed_s3(get_object: { body: "the dump" })
    stand_in_for_the_database
    stand_in_for_the_copy

    with_env(training_server) { TrainingDatabase.build!(Time.zone.parse(MOMENT)) }

    assert_equal %i[create_working copy load_copy queue_tables redact wind_back train dump drop_working
                    drop_tables load], @calls
    assert_equal [TrainingDatabase.dump_key(training_stamp)], s3_requests(:put_object).pluck(:key)
    assert_equal training_stamp, training_marker
  end

  # Until the redaction is done the working database holds everything the source holds.
  test "a build that fails drops its working database, and saves and replaces nothing" do
    use_stubbed_s3
    stand_in_for_the_database
    stand_in_for_the_copy
    stand_in(RedactDatabase, :execute) { raise ActiveRecord::StatementInvalid, "gone away" }

    with_env(training_server) do
      assert_raises(ActiveRecord::StatementInvalid) { TrainingDatabase.build!(Time.zone.parse(MOMENT)) }
    end

    assert_equal %i[create_working copy load_copy queue_tables drop_working], @calls
    assert_empty s3_requests(:put_object)
  end

  # A server whose database has no queue tables does not start, and only a build
  # makes them. The copy here has one of this database's queue tables and one it
  # lacks. Stood in for at the connection: neither TRUNCATE nor DROP comes back
  # with the test's transaction.
  test "a build makes the queue tables this database lacks, empties them all and drops none" do
    connection = ActiveRecord::Base.connection
    here = connection.tables.grep(TrainingDatabase::QUEUE_TABLES)
    made = []
    emptied = []
    dropped = []
    stand_in(TrainingDatabase, :queue_tables) { |_config| here.first(1) + ["solid_queue_made_up"] }
    stand_in(DatabaseDump, :dump) { |_config, to:, **options| made << options }
    stand_in(DatabaseDump, :load) { |_config, from:| made << :loaded }
    stand_in(connection, :truncate) { |table| emptied << table }
    stand_in(connection, :drop_table) { |*names, **| dropped.concat(names) }

    TrainingDatabase.send(:prepare_queue_tables, {}, {}, "queue-tables.sql")

    assert_equal [{ tables: ["solid_queue_made_up"], no_data: true, add_drop_table: false }, :loaded], made
    assert_includes emptied, "solid_queue_recurring_tasks"
    assert_equal here, emptied
    assert_empty dropped
  end

  test "a build refuses a database whose schema is newer than this image" do
    use_stubbed_s3
    stand_in_for_the_database
    stand_in_for_the_copy
    stand_in(DatabaseDump, :migration_versions) { |_config| ["29990101000000"] }

    with_env(training_server) do
      error = assert_raises(DatabaseDump::Error) { TrainingDatabase.build!(Time.zone.parse(MOMENT)) }

      assert_match "29990101000000", error.message
    end
    assert_empty @calls
  end

  # Run by hand, a build is reached without the deploy task's checks in front of it.
  test "a build refuses a server that is not the training server before it touches anything" do
    use_stubbed_s3
    stand_in_for_the_database
    stand_in_for_the_copy

    with_env(training_server.merge("RANGER_CLUBHOUSE_ENVIRONMENT" => "Staging")) do
      error = assert_raises(DatabaseDump::Error) { TrainingDatabase.build!(Time.zone.parse(MOMENT)) }

      assert_match "not Training", error.message
    end
    assert_empty @calls
  end

  # localhost and 127.0.0.1 are one machine, and the default source has a name.
  test "a build refuses to copy a database onto itself, however the host is written" do
    same_name = this_database.upcase
    stand_in_for_the_database
    stand_in_for_the_copy
    stand_in(DatabaseDump, :clone_source_config) { { host: "another-spelling", database: same_name } }

    with_env(training_server.merge("RANGER_DB_CLONE_FROM_DATABASE_NAME" => nil)) do
      error = assert_raises(DatabaseDump::Error) { TrainingDatabase.build!(Time.zone.parse(MOMENT)) }

      assert_match "copied from", error.message
    end
    assert_empty @calls
  end

  test "files written on training are kept under training/" do
    blob = Struct.new(:filename).new("x.jpg")

    with_env("RANGER_CLUBHOUSE_ENVIRONMENT" => "Training") do
      assert_equal "training/photos/x.jpg", PersonPhoto.new.send(:photo_key, blob)
    end
  end

  private

  def training_server
    { "RANGER_CLUBHOUSE_ENVIRONMENT" => "Training",
      GroundHogDay::ENVIRONMENT_VAR => MOMENT,
      TrainingDatabase::STAMP_VAR => training_stamp,
      "RANGER_DB_CLONE_FROM_HOST_NAME" => "production.example",
      "RANGER_DB_CLONE_FROM_DATABASE_NAME" => "ranger_ch_prod",
      "RANGER_DB_CLONE_FROM_USER_NAME" => "clone",
      "RANGER_DB_CLONE_FROM_PASSWORD" => "secret" }
  end

  def this_database
    DatabaseDump.primary_config[:database].to_s
  end

  def dumps(*stamps)
    stamps.map { { key: TrainingDatabase.dump_key(it) } }
  end

  def stand_in_for_the_database
    calls = @calls
    stand_in(DatabaseDump, :drop_database) { |_name| calls << :drop_working }
    stand_in_for_the_reload(calls)
  end

  def stand_in_for_the_marker(value)
    stand_in(TrainingDatabase, :marker) { value }
  end

  def stand_in_for_the_build
    calls = @calls
    stand_in(TrainingDatabase, :build!) { |_moment| calls << :build }
  end

  # Everything a build does to a database, recorded instead of done.
  def stand_in_for_the_copy
    calls = @calls
    stand_in(DatabaseDump, :migration_versions) { |_config| [] }
    stand_in(DatabaseDump, :create_working_database) { |_name| calls << :create_working }
    stand_in(DatabaseDump, :dump_without_logs) { |_config, _file| calls << :copy }
    stand_in(DatabaseDump, :load) { |_config, from:| calls << :load_copy }
    stand_in(TrainingDatabase, :prepare_queue_tables) { |*| calls << :queue_tables }
    stand_in(TrainingDatabase, :queue_tables) { |_config| [] }
    stand_in(DatabaseDump, :with_database) { |_name, &block| block.call }
    stand_in(RedactDatabase, :execute) { calls << :redact }
    stand_in(GroundHogDay, :build) { |_moment| calls << :wind_back }
    stand_in(GroundHogDay, :train_actives) { |_year| calls << :train }
    stand_in(DatabaseDump, :dump) do |_config, to:, **|
      calls << :dump
      File.write(to, "the redacted copy")
    end
  end
end
