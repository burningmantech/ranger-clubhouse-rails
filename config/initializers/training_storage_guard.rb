# frozen_string_literal: true

# A training server's database is a copy of production's, so the files its
# blobs name are production's, in the storage both servers read. It may forget
# such a file; it must never delete one. What it stores itself goes under
# training/ (PersonPhoto#photo_key, BmidExport, TrainingDatabase's dumps), so
# that is the only place it deletes from.
#
# ActiveStorage::Blob#delete is where every removal of a stored file ends: a
# purge, a replaced attachment, a destroyed record. The record goes as on any
# server; only the file stays. Code that deleted through the storage service or
# the AWS SDK instead would go around this, so none does, bar the build
# clearing its own older dumps, which it lists under training/dumps/.
# test/lib/training_storage_guard_test.rb holds it to this.
module TrainingStorageGuard
  OWN_PREFIX = "training/"

  def delete
    if Current.is_training? && !key.start_with?(OWN_PREFIX)
      Rails.logger.info { "Kept #{key} in storage: a training server deletes only under #{OWN_PREFIX}" }
    else
      super
    end
  end
end

ActiveSupport.on_load(:active_storage_blob) { prepend TrainingStorageGuard }
