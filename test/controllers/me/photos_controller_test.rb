# frozen_string_literal: true

require "test_helper"

class Me::PhotosControllerTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper

  setup do
    @person = person(:active_ranger)
    sign_in_as(@person)
  end

  # New tests

  test "should get new" do
    get new_me_profile_photo_url
    assert_response :success
  end

  test "new requires authentication" do
    sign_out

    get new_me_profile_photo_url
    assert_redirected_to root_path
  end

  test "new displays upload form" do
    get new_me_profile_photo_url
    assert_response :success

    assert_match /photo|upload/i, response.body
  end

  test "new displays the Take Selfie tab" do
    get new_me_profile_photo_url
    assert_response :success

    assert_select "#panel-camera-tab", text: /Take Selfie/
  end

  # Create tests

  test "create requires photo parameter" do
    post me_profile_photos_url
    assert_response :unprocessable_entity

    json = JSON.parse(response.body)
    # The controller catches ParameterMissing and returns an error
    assert json["error"].present?
  end

  test "create takes a PNG" do
    post me_profile_photos_url, params: { photo: fixture_file_upload("pixel.png", "image/png") }
    assert_response :created
  end

  test "create takes a HEIC sent as application/octet-stream" do
    # Chrome doesn't know HEIC, so that is the type it sends.
    post me_profile_photos_url, params: { photo: fixture_file_upload("pixel.heic", "application/octet-stream") }
    assert_response :created
  end

  test "create refuses a TIFF named and typed as a JPEG" do
    Tempfile.create(%w[tiff .jpg]) do |file|
      Vips::Image.black(8, 8).tiffsave(file.path)
      post me_profile_photos_url, params: { photo: Rack::Test::UploadedFile.new(file.path, "image/jpeg") }
    end
    assert_response :unprocessable_entity
    assert_equal PhotoUploadConcern::PHOTO_TYPE_ERROR, JSON.parse(response.body)["error"]
  end

  test "create refuses an AVIF, which the HEIF decoder opens" do
    post me_profile_photos_url, params: { photo: fixture_file_upload("pixel.avif", "image/avif") }
    assert_response :unprocessable_entity
    assert_equal PhotoUploadConcern::PHOTO_TYPE_ERROR, JSON.parse(response.body)["error"]
  end

  # SEC-INJECT-03: a small PNG whose header declares 20000x20000 is refused
  # from the header, before anything decodes it.
  test "create refuses a photo larger than the pixel ceiling" do
    Tempfile.create(%w[huge .png]) do |file|
      file.binmode
      file.write(png_declaring(20_000, 20_000))
      file.flush

      assert_no_difference -> { PersonPhoto.count } do
        post me_profile_photos_url, params: { photo: Rack::Test::UploadedFile.new(file.path, "image/png") }
      end
    end
    assert_response :unprocessable_entity
    assert_equal PhotoUploadConcern::PHOTO_PIXELS_ERROR, JSON.parse(response.body)["error"]
    assert_match "100 megapixels", PhotoUploadConcern::PHOTO_PIXELS_ERROR
  end

  # SEC-INJECT-11: the uploader gets a sentence, the Error Log the exception.
  test "create answers a failure with a fixed sentence and logs the exception" do
    ErrorLog.delete_all
    PersonPhoto.define_singleton_method(:new) { |*| raise "vips: /tmp/secret-path unreadable" }
    post me_profile_photos_url, params: { photo: fixture_file_upload("pixel.png", "image/png") }

    assert_response :unprocessable_entity
    assert_equal PhotoUploadConcern::UPLOAD_FAILED, JSON.parse(response.body)["error"]
    assert_equal 1, ErrorLog.where(error_type: "photo-upload-failed").count
  ensure
    PersonPhoto.singleton_class.remove_method(:new)
  end

  test "create bakes the EXIF orientation into the stored original" do
    require "vips"

    Tempfile.create(%w[portrait .jpg]) do |file|
      # A 40x20 file tagged "rotate 90° to display": a phone portrait shot.
      Vips::Image.black(40, 20)
                 .mutate { |m| m.set_type!(GObject::GINT_TYPE, "orientation", 6) }
                 .write_to_file(file.path)

      post me_profile_photos_url, params: { photo: Rack::Test::UploadedFile.new(file.path, "image/jpeg") }
    end
    assert_response :created

    photo = PersonPhoto.find(JSON.parse(response.body)["id"])
    photo.original.blob.open do |stored|
      image = Vips::Image.new_from_file(stored.path)
      assert_equal [20, 40], [image.width, image.height]
      # The tag is gone or a no-op: auto-rotating the stored file changes nothing
      rotated = Vips::Image.new_from_file(stored.path, autorotate: true)
      assert_equal [20, 40], [rotated.width, rotated.height]
    end
  end

  # Crop tests

  test "crop requires authentication" do
    sign_out

    # Create a photo first
    photo = PersonPhoto.create!(
      person: @person,
      status: PersonPhoto::UPLOADED,
      image_filename: "",
      orig_filename: "",
      profile_filename: ""
    )

    get crop_me_profile_photo_url(photo)
    assert_redirected_to root_path
  end

  # TR-DOMAIN-04: submitting, storing the crop and dropping the other pending
  # photos stand or fall together, so a failure leaves the photo re-croppable.
  test "crop_save leaves the photo pending when a later step fails" do
    ErrorLog.delete_all
    Tempfile.create(%w[photo .jpg]) do |file|
      Vips::Image.black(400, 500).write_to_file(file.path)
      post me_profile_photos_url, params: { photo: Rack::Test::UploadedFile.new(file.path, "image/jpeg") }
    end
    photo = PersonPhoto.find(JSON.parse(response.body)["id"])

    original = PersonPhoto.method(:delete_pending)
    PersonPhoto.define_singleton_method(:delete_pending) { |*| raise ActiveRecord::StatementInvalid, "lost" }
    patch crop_save_me_profile_photo_url(photo), as: :json, params: {
      cropping: { scale_x: 1, skew_x: 0, skew_y: 0, scale_y: 1, translate_x: 0, translate_y: 0 }
    }

    assert_response :unprocessable_entity
    assert_equal PhotoUploadConcern::CROP_FAILED, JSON.parse(response.body)["error"]
    assert_equal 1, ErrorLog.where(error_type: "photo-crop-failed").count
    photo.reload
    assert_equal PersonPhoto::UPLOADED, photo.status
    assert_not photo.has_cropping_data?
  ensure
    PersonPhoto.define_singleton_method(:delete_pending, original) if original
  end

  test "crop redirects when photo is no longer pending" do
    photo = PersonPhoto.create!(
      person: @person,
      status: PersonPhoto::APPROVED,
      image_filename: "",
      orig_filename: "",
      profile_filename: ""
    )

    get crop_me_profile_photo_url(photo)
    assert_redirected_to me_profile_path
  end

  # Note: Photo destroy tests are complex because they require proper
  # ActiveStorage attachments. These would need integration test setup.

  private

  # A PNG whose header declares the given size over a few bytes of pixels.
  def png_declaring(width, height)
    chunk = ->(type, data) { [data.bytesize].pack("N") + type + data + [Zlib.crc32(type + data)].pack("N") }
    "\x89PNG\r\n\x1a\n".b + chunk.("IHDR", [width, height, 8, 2, 0, 0, 0].pack("NNCCCCC")) +
      chunk.("IDAT", Zlib::Deflate.deflate("\0" * 100)) + chunk.("IEND", "")
  end
end
