# frozen_string_literal: true

require "test_helper"

# What the radio server asks the Clubhouse: a bearer key and a year in, a
# person's id and callsign out, and nothing written.
class Infrastructure::QueryControllerTest < ActionDispatch::IntegrationTest
  include PersonTestFactory

  YEAR = 2027
  TOKEN = "radio-server-test-key"
  NOBODY = { "person" => nil, "shift" => nil, "pod" => nil }.freeze

  setup do
    travel_to Time.zone.local(YEAR, 8, 30, 15, 0, 0)
    Current.reset
    Setting.find_or_initialize_by(name: Setting::INFRASTRUCTURE_QUERY_TOKEN).update!(value: TOKEN)

    @dirt = Position.create!(id: Position::DIRT, title: "Dirt", type: Position::TYPE_FRONTLINE, active: true)
    @holder = create_person("Hubcap")
    @radio = Asset.create!(barcode: "1417", type: Asset::TYPE_RADIO, year: YEAR)
  end

  teardown do
    Current.reset
  end

  def ask(path, token: TOKEN, **params)
    get path, params:, headers: token ? { "Authorization" => "Bearer #{token}" } : {}
  end

  def ask_holder(barcode = "1417", year: YEAR)
    ask(infrastructure_query_radio_holder_path, barcode:, year:)
    assert_response :success
    JSON.parse(response.body)
  end

  def ask_radios(year = YEAR)
    ask(infrastructure_query_checked_out_radios_path, year:)
    assert_response :success
    JSON.parse(response.body)
  end

  def check_out(asset, person = @holder, at: Current.time - 1.hour, **attributes)
    PersonAsset.create!(asset:, person:, checked_out: at, **attributes)
  end

  def sign_in(person = @holder, position = @dirt, **attributes)
    Timesheet.create!(person_id: person.id, position_id: position.id, on_duty: Time.zone.local(YEAR, 8, 30, 14, 5, 0),
                      additional_notes: "signed in", **attributes)
  end

  def new_pod = Pod.create!(type: Pod::TYPE_SHIFT)

  def join(pod, person, shift, **attributes)
    PersonPod.create!(pod:, person:, timesheet_id: shift.id, **attributes)
  end

  def refused
    assert_response :unauthorized
    assert_equal "Bearer", response.headers["WWW-Authenticate"]
    assert_empty response.body
  end

  # ------------------------------------------------------------------ key

  test "a request with no key, a malformed one or the wrong one is refused" do
    [infrastructure_query_radio_holder_path, infrastructure_query_checked_out_radios_path].each do |path|
      get path, params: { barcode: "1417", year: YEAR }
      refused

      ask path, token: "not-the-key", barcode: "1417", year: YEAR
      refused

      # As long as the key, so the bytes are compared and not just the length.
      ask path, token: TOKEN.tr("k", "x"), barcode: "1417", year: YEAR
      refused

      get path, params: { barcode: "1417", year: YEAR }, headers: { "Authorization" => "Basic #{TOKEN}" }
      refused

      get path, params: { barcode: "1417", year: YEAR }, headers: { "Authorization" => "Bearer" }
      refused
    end
  end

  test "every request is refused while the setting is blank, whatever key comes" do
    Setting.find(Setting::INFRASTRUCTURE_QUERY_TOKEN).update!(value: "")
    ask infrastructure_query_radio_holder_path, barcode: "1417", year: YEAR
    refused
    ask infrastructure_query_radio_holder_path, token: "", barcode: "1417", year: YEAR
    refused

    Setting.find(Setting::INFRASTRUCTURE_QUERY_TOKEN).destroy!
    ask infrastructure_query_checked_out_radios_path, year: YEAR
    refused
  end

  test "a key saved with a space around it still matches" do
    Setting.find(Setting::INFRASTRUCTURE_QUERY_TOKEN).update!(value: " #{TOKEN} ")

    assert_equal({ "barcodes" => [] }, ask_radios)
  end

  test "the key is checked before the parameters" do
    get infrastructure_query_radio_holder_path
    refused
  end

  # ----------------------------------------------------------- parameters

  test "a missing barcode, a missing year and a year that is not a whole number are bad requests" do
    ask infrastructure_query_radio_holder_path, year: YEAR
    assert_response :bad_request

    ask infrastructure_query_radio_holder_path, barcode: "1417"
    assert_response :bad_request

    ["abc", "2027abc", "2027.5", ""].each do |year|
      ask(infrastructure_query_radio_holder_path, barcode: "1417", year:)
      assert_response :bad_request, "year=#{year.inspect}"
    end

    ask infrastructure_query_checked_out_radios_path
    assert_response :bad_request

    ask infrastructure_query_checked_out_radios_path, year: "abc"
    assert_response :bad_request
  end

  test "a year no calendar holds is answered like a year with no radios" do
    check_out(@radio)

    [0, -1, 99_999, 10**20].each do |year|
      assert_equal NOBODY, ask_holder(year:), "year=#{year}"
      assert_equal({ "barcodes" => [] }, ask_radios(year), "year=#{year}")
    end
  end

  test "a barcode that is not text is a bad request, not a crash" do
    file = Rack::Test::UploadedFile.new(StringIO.new("1417"), "text/plain", original_filename: "barcode.txt")

    post infrastructure_query_radio_holder_path(year: YEAR), params: { barcode: file },
         headers: { "Authorization" => "Bearer #{TOKEN}", "X-Http-Method-Override" => "GET" }

    assert_response :bad_request
  end

  # ---------------------------------------------------------- radio-holder

  test "a radio held by someone on shift in a pod names them, the shift and their partners by callsign" do
    check_out(@radio)
    shift = sign_in
    pod = new_pod
    join(pod, @holder, shift)
    zephyr = create_person("Zephyr")
    bucket = create_person("Bucket")
    join(pod, zephyr, sign_in(zephyr))
    join(pod, bucket, sign_in(bucket))

    body = ask_holder

    assert_equal "application/json", response.media_type
    assert_equal "no-store", response.headers["Cache-Control"]
    assert_equal({
      "person" => { "id" => @holder.id, "callsign" => "Hubcap" },
      "shift" => { "position_id" => Position::DIRT, "position_title" => "Dirt",
                   "on_duty" => shift.reload.on_duty.iso8601(3) },
      "pod" => { "id" => pod.id, "partners" => [{ "id" => bucket.id, "callsign" => "Bucket" },
                                                 { "id" => zephyr.id, "callsign" => "Zephyr" }] }
    }, body)
    # ISO 8601 with Phoenix's offset. The hour is the stored wall clock, which
    # a machine on another zone reads differently (AGENTS.md > Time).
    assert_match(/\A2027-08-30T\d\d:05:00\.000-07:00\z/, body["shift"]["on_duty"])
  end

  test "the answer costs the same queries however many partners there are" do
    check_out(@radio)
    pod = new_pod
    join(pod, @holder, sign_in)
    %w[Bucket Zephyr Anvil].each { |callsign| create_person(callsign).then { |person| join(pod, person, sign_in(person)) } }

    # The key, read fresh on every call, then checkout with holder, shift,
    # position, pod and partners. The seventh is the Request Log's own switch,
    # a setting production keeps in its cache and the test's null store cannot.
    assert_queries_count(7) { ask_holder }
    assert_equal %w[Anvil Bucket Zephyr], JSON.parse(response.body).dig("pod", "partners").pluck("callsign")
  end

  test "a holder who is not on shift has no shift and no pod" do
    check_out(@radio)
    sign_in(@holder, @dirt, off_duty: Time.zone.local(YEAR, 8, 30, 14, 30, 0))

    assert_equal({ "person" => { "id" => @holder.id, "callsign" => "Hubcap" }, "shift" => nil, "pod" => nil },
                 ask_holder)
  end

  test "a holder on shift in no pod has a shift and no pod" do
    check_out(@radio)
    sign_in

    body = ask_holder

    assert_equal Position::DIRT, body["shift"]["position_id"]
    assert_nil body["pod"]
    assert_equal %w[person shift pod], body.keys
  end

  test "a holder alone in a pod has no partners" do
    check_out(@radio)
    pod = new_pod
    join(pod, @holder, sign_in)

    assert_equal({ "id" => pod.id, "partners" => [] }, ask_holder["pod"])
  end

  test "a mentor pod is nobody's walking pod, whatever position its members are on" do
    mentor = Position.create!(id: Position::MENTOR, title: "Mentor", type: Position::TYPE_FRONTLINE, active: true)
    lead = Position.create!(id: Position::MENTOR_LEAD, title: "Mentor Lead", type: Position::TYPE_FRONTLINE, active: true)
    bucket = create_person("Bucket")
    check_out(@radio)
    check_out(Asset.create!(barcode: "1418", type: Asset::TYPE_RADIO, year: YEAR), bucket)
    shift = sign_in(@holder, lead)
    pod = Pod.create!(type: Pod::TYPE_MENTOR)
    join(pod, @holder, shift)
    join(pod, bucket, sign_in(bucket, mentor))

    body = ask_holder

    assert_equal({ "position_id" => Position::MENTOR_LEAD, "position_title" => "Mentor Lead",
                   "on_duty" => shift.reload.on_duty.iso8601(3) }, body["shift"])
    assert_nil body["pod"]
    assert_nil ask_holder("1418")["pod"]

    # The pod's kind decides, not the position: the same shift in a pod of
    # another kind walks with it.
    walking = new_pod
    join(walking, @holder, shift)
    assert_equal walking.id, ask_holder["pod"]["id"]
  end

  test "a pod joined before signing in counts from the day the shift began, and no earlier" do
    check_out(@radio)
    sign_in
    PersonPod.create!(pod: new_pod, person: @holder, joined_at: Time.zone.local(YEAR, 8, 29, 13, 50, 0))

    assert_nil ask_holder["pod"]

    pod = new_pod
    PersonPod.create!(pod:, person: @holder, joined_at: Time.zone.local(YEAR, 8, 30, 13, 50, 0))
    assert_equal pod.id, ask_holder["pod"]["id"]
  end

  test "a partner who is not on duty is not listed, though nothing stamped them as gone" do
    check_out(@radio)
    pod = new_pod
    join(pod, @holder, sign_in)
    PersonPod.create!(pod:, person: create_person("Waiting"))
    gone = create_person("Gone")
    join(pod, gone, sign_in(gone, @dirt, off_duty: Current.time - 5.minutes))
    bucket = create_person("Bucket")
    PersonPod.create!(pod:, person: bucket)
    sign_in(bucket)

    assert_equal [{ "id" => bucket.id, "callsign" => "Bucket" }], ask_holder["pod"]["partners"]
  end

  test "a partner who was removed from the pod or whose shift ended is not listed" do
    check_out(@radio)
    pod = new_pod
    join(pod, @holder, sign_in)
    removed = create_person("Removed")
    join(pod, removed, sign_in(removed), removed_at: Current.time)
    left = create_person("Left")
    join(pod, left, sign_in(left), left_at: Current.time)
    bucket = create_person("Bucket")
    join(pod, bucket, sign_in(bucket))

    assert_equal [{ "id" => bucket.id, "callsign" => "Bucket" }], ask_holder["pod"]["partners"]
  end

  test "a pod the holder was removed from, or joined on an earlier shift, is not their pod" do
    check_out(@radio)
    earlier = sign_in(@holder, @dirt, on_duty: Time.zone.local(YEAR, 8, 29, 8, 0, 0),
                                      off_duty: Time.zone.local(YEAR, 8, 29, 14, 0, 0))
    shift = sign_in
    join(new_pod, @holder, earlier)
    join(new_pod, @holder, shift, removed_at: Current.time)

    assert_nil ask_holder["pod"]

    pod = new_pod
    join(pod, @holder, shift)
    assert_equal pod.id, ask_holder["pod"]["id"]
  end

  test "of two open checkouts of one radio the newest names the holder" do
    # The later checkout is written first, so its row is the older one: the
    # time decides, not the order the rows arrived in.
    check_out(@radio)
    check_out(@radio, create_person("Earlier"), at: Current.time - 3.hours)

    assert_equal "Hubcap", ask_holder["person"]["callsign"]
  end

  test "a radio that was checked back in, and a barcode nobody knows, are held by nobody" do
    check_out(@radio, checked_in: Current.time - 10.minutes)

    assert_equal NOBODY, ask_holder
    assert_equal NOBODY, ask_holder("no-such-radio")
  end

  test "another year's radio of the same barcode, and a checkout from another year, are held by nobody" do
    check_out(Asset.create!(barcode: "1417", type: Asset::TYPE_RADIO, year: YEAR - 1))
    assert_equal NOBODY, ask_holder

    check_out(@radio, at: Time.zone.local(YEAR - 1, 8, 30, 14, 0, 0))
    assert_equal NOBODY, ask_holder
  end

  test "an asset of another type is not a radio, whatever its barcode" do
    @radio.update!(type: Asset::TYPE_DESKTOP_RADIO)
    check_out(@radio)

    assert_equal NOBODY, ask_holder
  end

  # ---------------------------------------------------- checked-out-radios

  test "checked-out-radios lists the year's radios that are out, sorted and once each" do
    other = create_person("Bucket")
    check_out(@radio)
    check_out(@radio, other)
    check_out(Asset.create!(barcode: "1002", type: Asset::TYPE_RADIO, year: YEAR), other)
    check_out(Asset.create!(barcode: "1001", type: Asset::TYPE_RADIO, year: YEAR), other)
    check_out(Asset.create!(barcode: "1003", type: Asset::TYPE_RADIO, year: YEAR), checked_in: Current.time)
    check_out(Asset.create!(barcode: "1004", type: Asset::TYPE_RADIO, year: YEAR - 1))
    check_out(Asset.create!(barcode: "1005", type: Asset::TYPE_DESKTOP_RADIO, year: YEAR))
    Asset.create!(barcode: "1006", type: Asset::TYPE_RADIO, year: YEAR)

    body = ask_radios

    assert_equal({ "barcodes" => %w[1001 1002 1417] }, body)
    assert_equal "application/json", response.media_type
    assert_equal "no-store", response.headers["Cache-Control"]
  end

  test "checked-out-radios with no radios out is an empty list" do
    assert_equal({ "barcodes" => [] }, ask_radios)
  end

  # ------------------------------------------------------------ the server

  test "a call, answered or refused, writes its Request Log row and nothing else" do
    # The fixtures turn the Request Log off; production has it on.
    Setting.find(Setting::REQUEST_LOG_ENABLED).update!(value: "true")
    check_out(@radio)

    assert_no_difference ["ActionLog.count", "ErrorLog.count"] do
      assert_difference "RequestLog.count", 3 do
        ask_holder
        ask_radios
        ask infrastructure_query_radio_holder_path, token: "not-the-key", barcode: "1417", year: YEAR
        refused
      end
    end
    assert_equal [200, 200, 401], RequestLog.order(:id).last(3).map(&:status)
  end

  # Production checks the Host (config.hosts, from RANGER_CLUBHOUSE_HOST) and
  # the radio server calls Puma by its container name. The test environment
  # checks none, so the check is put in front of the application here, with
  # the exemptions the application is configured with.
  test "a request by container name is answered where the Host is checked" do
    guarded = Rack::MockRequest.new(
      ActionDispatch::HostAuthorization.new(Rails.application, ["clubhouse.example"],
                                            **Rails.application.config.host_authorization)
    )

    answer = guarded.get("/infrastructure/query/checked-out-radios?year=#{YEAR}",
                         "HTTP_HOST" => "web:3000", "HTTP_AUTHORIZATION" => "Bearer #{TOKEN}")
    assert_equal 200, answer.status
    assert_equal({ "barcodes" => [] }, JSON.parse(answer.body))

    assert_equal 401, guarded.get("/infrastructure/query/radio-holder", "HTTP_HOST" => "web:3000").status
    assert_equal 200, guarded.get("/up", "HTTP_HOST" => "10.0.0.7").status
    assert_equal 403, guarded.get("/infrastructure/sms/inbound", "HTTP_HOST" => "web:3000").status
    assert_equal 403, guarded.get("/", "HTTP_HOST" => "web:3000").status

    # The router squeezes a doubled slash, so the exemption does too; nothing
    # else under the prefix is let past.
    assert_equal 401, guarded.get("/", "PATH_INFO" => "//infrastructure/query/radio-holder", "HTTP_HOST" => "web:3000").status
    assert_equal 403, guarded.get("/infrastructure/query/..", "HTTP_HOST" => "web:3000").status
    assert_equal 403, guarded.get("/infrastructure/query/nope", "HTTP_HOST" => "web:3000").status
  end
end
