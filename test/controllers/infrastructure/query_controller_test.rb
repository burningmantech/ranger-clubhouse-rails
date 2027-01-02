# frozen_string_literal: true

require "test_helper"

# What the radio server asks the Clubhouse: a bearer key and a year in, a
# person's id and callsign out, and nothing written but the Request Log's row.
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

  # A pod belongs to the shift of its slot: 14:00 to 20:00 here, the shift
  # sign_in signs in to, unless a test says otherwise.
  def new_pod(type: Pod::TYPE_SHIFT, begins: Time.zone.local(YEAR, 8, 30, 14, 0, 0), ends: begins + 6.hours)
    Pod.create!(type:, slot: Slot.create!(position_id: @dirt.id, begins:, ends:, description: "Dirt", max: 20))
  end

  def join(pod, person, **attributes) = PersonPod.create!(pod:, person:, **attributes)

  # Someone else in the pod and on duty.
  def partner(pod, callsign, **attributes)
    create_person(callsign).tap do |person|
      join(pod, person, **attributes)
      sign_in(person)
    end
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
    join(pod, @holder)
    zephyr = partner(pod, "Zephyr")
    bucket = partner(pod, "Bucket")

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
    sign_in
    pod = new_pod
    join(pod, @holder)
    %w[Bucket Zephyr Anvil].each { |callsign| partner(pod, callsign) }

    # The key, read fresh on every call, then checkout with holder, shift,
    # position, pod and partners. The seventh is the Request Log's own switch,
    # a setting production keeps in its cache and the test's null store cannot.
    assert_queries_count(7) { ask_holder }
    assert_equal %w[Anvil Bucket Zephyr], JSON.parse(response.body).dig("pod", "partners").pluck("callsign")
  end

  test "a holder who is not on shift has no shift and no pod, though they are in one" do
    check_out(@radio)
    sign_in(@holder, @dirt, off_duty: Time.zone.local(YEAR, 8, 30, 14, 30, 0))
    join(new_pod, @holder)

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
    sign_in
    pod = new_pod
    join(pod, @holder)

    assert_equal({ "id" => pod.id, "partners" => [] }, ask_holder["pod"])
  end

  test "a mentor pod is nobody's walking pod, whatever position its members are on" do
    mentor = Position.create!(id: Position::MENTOR, title: "Mentor", type: Position::TYPE_FRONTLINE, active: true)
    lead = Position.create!(id: Position::MENTOR_LEAD, title: "Mentor Lead", type: Position::TYPE_FRONTLINE, active: true)
    bucket = create_person("Bucket")
    check_out(@radio)
    check_out(Asset.create!(barcode: "1418", type: Asset::TYPE_RADIO, year: YEAR), bucket)
    shift = sign_in(@holder, lead)
    sign_in(bucket, mentor)
    pod = new_pod(type: Pod::TYPE_MENTOR)
    join(pod, @holder)
    join(pod, bucket)

    body = ask_holder

    assert_equal({ "position_id" => Position::MENTOR_LEAD, "position_title" => "Mentor Lead",
                   "on_duty" => shift.reload.on_duty.iso8601(3) }, body["shift"])
    assert_nil body["pod"]
    assert_nil ask_holder("1418")["pod"]

    # The pod's kind decides, not the position: someone signed in as a Mentor
    # in a pod of another kind walks with it.
    walking = new_pod
    join(walking, bucket)
    assert_equal walking.id, ask_holder("1418")["pod"]["id"]
  end

  test "a resumed shift and a split one keep their pod, though the sign-out stamped the membership" do
    check_out(@radio)
    shift = sign_in
    pod = new_pod
    membership = join(pod, @holder, timesheet_id: shift.id)

    # Signed out by mistake, then Resume: the same entry, open again.
    shift.update!(off_duty: Current.time)
    assert_not_nil membership.reload.left_at
    shift.update!(off_duty: nil)
    assert_equal pod.id, ask_holder["pod"]["id"]

    # A split: that entry ends and another begins in the next position.
    shift.update!(off_duty: Current.time)
    tech = Position.create!(title: "Tech Ops", type: Position::TYPE_FRONTLINE, active: true)
    sign_in(@holder, tech, on_duty: Current.time)

    body = ask_holder
    assert_equal tech.id, body["shift"]["position_id"]
    assert_equal pod.id, body["pod"]["id"]
  end

  test "a pod joined before signing in, the evening before included, is theirs once they are on duty" do
    check_out(@radio)
    pod = new_pod
    join(pod, @holder, joined_at: Time.zone.local(YEAR, 8, 29, 21, 0, 0))

    assert_nil ask_holder["pod"]

    sign_in
    assert_equal pod.id, ask_holder["pod"]["id"]
  end

  test "of pods on back-to-back shifts under one entry the later shift's is theirs, then the newest membership" do
    check_out(@radio)
    sign_in(@holder, @dirt, on_duty: Time.zone.local(YEAR, 8, 30, 8, 5, 0))
    # The later shift's pod is joined first, so its row is the older one: the
    # slot decides, not the order the rows arrived in.
    later = new_pod
    join(later, @holder)
    join(new_pod(begins: Time.zone.local(YEAR, 8, 30, 8, 0, 0)), @holder)

    assert_equal later.id, ask_holder["pod"]["id"]

    # Moved to another pod of that shift, and never removed from the first.
    moved = new_pod
    join(moved, @holder)
    assert_equal moved.id, ask_holder["pod"]["id"]
  end

  test "a pod of the next shift is theirs from an hour before it begins, and no sooner" do
    check_out(@radio)
    sign_in
    join(new_pod(begins: Time.zone.local(YEAR, 8, 30, 16, 1, 0)), @holder)

    assert_nil ask_holder["pod"]

    pod = new_pod(begins: Time.zone.local(YEAR, 8, 30, 16, 0, 0))
    join(pod, @holder)
    assert_equal pod.id, ask_holder["pod"]["id"]
  end

  test "a pod the holder was removed from, or of a shift that ended before they signed in, is not their pod" do
    check_out(@radio)
    # Never removed from the morning's pod, as almost nobody is.
    join(new_pod(begins: Time.zone.local(YEAR, 8, 30, 8, 0, 0)), @holder)
    sign_in
    join(new_pod, @holder, removed_at: Current.time)

    assert_nil ask_holder["pod"]

    pod = new_pod
    join(pod, @holder)
    assert_equal pod.id, ask_holder["pod"]["id"]
  end

  test "a partner who was removed from the pod, or is not on duty though never removed, is not listed" do
    check_out(@radio)
    sign_in
    pod = new_pod
    join(pod, @holder)
    partner(pod, "Removed", removed_at: Current.time)
    join(pod, create_person("Waiting"))
    gone = create_person("Gone")
    join(pod, gone)
    sign_in(gone, @dirt, off_duty: Current.time - 5.minutes)
    bucket = partner(pod, "Bucket")

    assert_equal [{ "id" => bucket.id, "callsign" => "Bucket" }], ask_holder["pod"]["partners"]
  end

  test "a partner on duty is listed whatever their membership says of its shift" do
    check_out(@radio)
    sign_in
    pod = new_pod
    join(pod, @holder)
    anvil = create_person("Anvil")
    join(pod, anvil, timesheet_id: sign_in(anvil).id, left_at: Current.time - 30.minutes)
    partner(pod, "Bucket")

    assert_equal %w[Anvil Bucket], ask_holder["pod"]["partners"].pluck("callsign")
    assert_equal [nil, nil], PersonPod.where(pod:).where.not(person: [@holder, anvil]).pick(:timesheet_id, :left_at)
  end

  test "a partner whose open entry began after the pod's shift ended, or in another year, is on another walk" do
    travel_to Time.zone.local(YEAR, 8, 30, 21, 0, 0)
    check_out(@radio)
    sign_in
    pod = new_pod
    join(pod, @holder)
    night = create_person("Night")
    join(pod, night)
    sign_in(night, @dirt, on_duty: Time.zone.local(YEAR, 8, 30, 20, 30, 0))
    stale = create_person("Stale")
    join(pod, stale)
    sign_in(stale, @dirt, on_duty: Time.zone.local(YEAR - 1, 8, 30, 14, 5, 0))
    partner(pod, "Bucket")

    # The holder has stayed out past the end of the shift and still has the pod.
    assert_equal({ "id" => pod.id, "partners" => [{ "id" => Person.find_by!(callsign: "Bucket").id, "callsign" => "Bucket" }] },
                 ask_holder["pod"])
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
