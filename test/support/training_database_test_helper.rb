# frozen_string_literal: true

require "active_storage/service/s3_service"

# For tests of the training database's build and reload.
#
# None of them may copy, drop or load a real database: a dropped table does not
# come back with the test's transaction, and the worktrees share the test
# databases. Nor may one wait for the database to be free of other connections:
# another checkout's test run is connected to the same one. They stand in for
# the methods that would, and check what is decided, what is refused and the
# order things happen in.
module TrainingDatabaseTestHelper
  # A deploy's stamp no other test worker is using. The reload downloads its
  # dump to tmp/ under this name, and tests of one class run in several workers
  # at once. Worked out when asked, not as a constant: the workers are forked
  # after the test files are read.
  def training_stamp
    pid = Process.pid
    format("2026-12-01T%02d:%02d:%02dZ", pid / 3600 % 24, pid / 60 % 60, pid % 60)
  end

  # Active Storage on an S3 service whose client answers from a script.
  # Put back, with the files the reload downloaded, by restore_training_stand_ins.
  def use_stubbed_s3(**responses)
    @training_disk ||= ActiveStorage::Blob.service
    @training_s3 = ActiveStorage::Service::S3Service.new(bucket: "test-bucket", region: "us-west-2",
                                                         stub_responses: true,
                                                         access_key_id: "key", secret_access_key: "secret")
    responses.each { |operation, response| @training_s3.bucket.client.stub_responses(operation, response) }
    ActiveStorage::Blob.service = @training_s3
  end

  def s3_requests(operation)
    @training_s3.bucket.client.api_requests.select { it[:operation_name] == operation }.map { it[:params] }
  end

  # Replace a class method until the test ends. A private one stays private once
  # it is put back.
  def stand_in(object, name, &block)
    @training_stand_ins ||= []
    @training_stand_ins << [object, name, object.method(name), object.singleton_class.private_method_defined?(name)]
    object.define_singleton_method(name, &block)
  end

  # The drop and the load, the two things no test may really do, and the wait
  # for every other connection to close that a deploy's reload and a server's
  # build begin with.
  def stand_in_for_the_reload(calls, load_fails: false)
    stand_in(TrainingDatabase, :wait_until_alone!) { calls << :wait }
    stand_in(GroundHogDay, :drop_reloadable_tables) { calls << :drop_tables }
    stand_in(DatabaseDump, :load_gzip) do |_config, from:|
      calls << (File.exist?(from) ? :load : :load_without_a_file)
      raise DatabaseDump::Error, "stopped half way" if load_fails
    end
  end

  # Call from teardown.
  def restore_training_stand_ins
    (@training_stand_ins || []).reverse_each do |object, name, original, was_private|
      object.define_singleton_method(name, original)
      object.singleton_class.send(:private, name) if was_private
    end
    ActiveStorage::Blob.service = @training_disk if @training_disk
    FileUtils.rm_f(Dir[Rails.root.join("tmp", "#{training_stamp}.sql.gz*")])
  end

  def training_marker
    ActiveRecord::Base.connection_pool.internal_metadata[TrainingDatabase::MARKER]
  end
end
