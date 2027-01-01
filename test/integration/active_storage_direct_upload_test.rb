# frozen_string_literal: true

require "test_helper"

# Active Storage's engine routes, as the app leaves them: direct uploads are
# refused (SEC-INFRA-06), and a file served through the proxy may be kept by the
# reader's own browser only (OPT-PERF-WEB-03).
class ActiveStorageDirectUploadTest < ActionDispatch::IntegrationTest
  test "a direct upload is refused and creates no blob" do
    assert_no_difference -> { ActiveStorage::Blob.count } do
      post "/rails/active_storage/direct_uploads",
           params: { blob: { filename: "x.html", byte_size: 10, checksum: "abc", content_type: "text/html" } },
           as: :json
    end

    assert_response :not_found
  end

  test "a proxied file is cached privately and a replacement gets a new address" do
    first = upload("first")
    get rails_storage_proxy_path(first)

    assert_response :success
    assert_equal "private, max-age=31536000, immutable", response.headers["Cache-Control"]

    # A replaced photo is a new blob, so its address changes and no long-cached
    # copy of the old one can stand in for it.
    second = upload("second")

    assert_not_equal rails_storage_proxy_path(first), rails_storage_proxy_path(second)
  end

  private

  def upload(text)
    ActiveStorage::Blob.create_and_upload!(io: StringIO.new(text), filename: "photo.jpg",
                                           content_type: "image/jpeg")
  end
end
