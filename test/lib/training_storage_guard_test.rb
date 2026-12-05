# frozen_string_literal: true

require "test_helper"

# A training server's database is a copy of production's, so the files its
# blobs name are production's. It forgets such a file and never deletes it;
# what it stored itself is under training/ and goes as on any server.
class TrainingStorageGuardTest < ActiveSupport::TestCase
  include EnvTestHelper

  setup { @keys = [] }

  # Straight to the service: a file the guard kept would otherwise stay in
  # tmp/storage from run to run.
  teardown { @keys.each { |key| ActiveStorage::Blob.service.delete(key) } }

  test "a training server forgets a file outside training/ and leaves it in storage" do
    %w[production/photos/guard.jpg photos/guard.jpg exports/guard.csv trainingx/guard.jpg guard].each do |key|
      blob = stored(key)

      as_server("Training") { blob.purge }

      assert_not ActiveStorage::Blob.exists?(blob.id), "#{key} kept its record"
      assert blob.service.exist?(key), "#{key} was deleted"
    end
  end

  test "a training server deletes a file of its own, under training/" do
    blob = stored("training/photos/guard.jpg")

    as_server("Training") { blob.purge }

    assert_not ActiveStorage::Blob.exists?(blob.id)
    assert_not blob.service.exist?(blob.key)
  end

  test "any other server deletes the file" do
    ["Production", "Staging", nil].each do |label|
      blob = stored("production/photos/guard-#{label || "unlabelled"}.jpg")

      as_server(label) { blob.purge }

      assert_not blob.service.exist?(blob.key), "#{label.inspect} kept #{blob.key}"
    end
  end

  private

  def stored(key)
    @keys << key
    ActiveStorage::Blob.create_and_upload!(key:, io: StringIO.new("x"), filename: File.basename(key))
  end

  def as_server(label, &) = with_env("RANGER_CLUBHOUSE_ENVIRONMENT" => label, &)
end
