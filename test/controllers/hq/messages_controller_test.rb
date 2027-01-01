# frozen_string_literal: true

require "test_helper"

# The HQ twin of Person::MessagesControllerTest. The mailbox behaviour itself
# lives in MessagesConcern and the two-way compose in MessageDirectionConcern,
# both already covered by the person test, so the assertions here concentrate
# on what is genuinely new in the HQ port:
#
#   * the widened audience — Shift Management alone reaches this mailbox, where
#     the person page demands Event Management and the sidebar link-out it
#     replaces was invisible to the window operator entirely;
#   * the promise that the operator never leaves /hq, i.e. no page in this
#     namespace links or redirects back into /person;
#   * that the shared behaviour survived being mounted in a second namespace —
#     viewing still does not mark read, and both compose directions still work.
class Hq::MessagesControllerTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
  include GroupMessageTestHelper
  include TimesheetAdminTestHelper

  setup do
    Rails.cache.clear
    Current.reset

    # The window operator deliberately holds Shift Management and nothing else.
    @viewer = person(:ranger_with_custom_gender)
    @subject = person(:active_ranger)
    @other = person(:retired_ranger)

    # messaging_permitted? requires last_seen_at
    @subject.update!(last_seen_at: 1.day.ago)
    @other.update!(last_seen_at: 1.day.ago)

    ensure_role(Role::ADMIN, "Admin")
    ensure_role(Role::SHIFT_MANAGEMENT, "Shift Management")
    grant_role(@viewer, Role::SHIFT_MANAGEMENT)

    # The HQ shell loads PersonEventInfo, whose training lookup falls back to
    # Position.find(Position::TRAINING) — the fixtures do not pin that id.
    Position.find_or_create_by!(id: Position::TRAINING) do |position|
      position.title = "In-Person Training"
      position.type = Position::TYPE_TRAINING
      position.active = true
    end

    sign_in_as(@viewer)
  end

  teardown do
    Current.reset
    Rails.cache.clear
  end

  # --- Access control ---------------------------------------------------------

  test "redirects away when the HQ Window Interface setting is off" do
    Setting.find_or_create_by(name: Setting::HQ_WINDOW_INTERFACE_ENABLED).update!(value: "false")

    get hq_messages_path(@subject)

    assert_redirected_to person_path(@subject)
  end

  test "requires the admin or shift management permission" do
    sign_in_as(@subject) # holds no roles at all

    get hq_messages_path(@viewer)

    assert_redirected_to me_root_path
  end

  # The whole point of the port: the person page needs Event Management, which
  # the window operator does not hold, so before this existed the HQ sidebar
  # hid Messages from the primary HQ persona.
  test "a shift management only operator reaches every HQ mailbox page" do
    assert_equal [Role::SHIFT_MANAGEMENT], @viewer.person_role.pluck(:role_id),
                 "the viewer must hold Shift Management and nothing else for this test to mean anything"

    message = create_message(@other, @subject, "Hello", "Body")

    [
      hq_messages_path(@subject),
      hq_message_path(@subject, message),
      new_hq_message_path(@subject, direction: "to"),
      new_hq_message_path(@subject, direction: "from")
    ].each do |path|
      get path
      assert_response :success, "#{path} should be reachable with Shift Management alone"
    end
  end

  # --- Staying inside the shell -------------------------------------------------

  test "index renders inside the HQ shell with hq scoped links" do
    create_message(@other, @subject, "Hello Subject", "A message body")

    get hq_messages_path(@subject)

    assert_response :success
    assert_match "Hello Subject", response.body
    # The HTML index must still get the shell chrome — :index is in the
    # skip_before_action list and only gets load_hq_shell back on html.
    assert_select "a[href='#{person_path(@subject)}']", text: /Switch to Person Manage/
    # The back link leaves the mailbox, so it names the HQ home, not the person page.
    assert_select "a[href='#{hq_shift_manage_path(@subject)}']", text: /Shift Check In\/Out/
    assert_select "a[href='#{new_hq_message_path(@subject, direction: "to")}']"
    assert_select "a[href='#{new_hq_message_path(@subject, direction: "to", from: "me")}']",
                  text: "Send Message to #{@subject.callsign} from me (#{@viewer.callsign})"
    assert_select "a[href='#{new_hq_message_path(@subject, direction: "from")}']"
    # Scoped to the mailbox: the HQ shell chrome deliberately keeps a "Switch to
    # Person Manage" escape hatch and the Assets / Training link-outs, so a blanket
    # no-/person assertion would pin the shell rather than this page.
    assert_select "a[href^='#{person_messages_path(@subject)}']", false,
                  "the HQ mailbox must not link into the /person mailbox"
  end

  test "the compose and thread pages link back to the HQ mailbox" do
    message = create_message(@other, @subject, "Thread Top", "Body")

    [new_hq_message_path(@subject, direction: "to"), hq_message_path(@subject, message)].each do |path|
      get path
      assert_response :success
      assert_select "a[href='#{hq_messages_path(@subject)}']", text: /#{@subject.callsign} Messages/
      assert_select "a[href='#{person_messages_path(@subject)}']", false,
                    "#{path} must not link back into /person"
    end
  end

  # The folder tabs are turbo-stream links, so this is the hottest path in the
  # page — it deliberately skips the shell loader and must still answer.
  test "folder switching answers turbo streams without the shell, and unread falls back to inbox" do
    undelivered = create_message(@other, @subject, "Needs Handoff", "Body")
    delivered = create_message(@other, @subject, "Already Handed Over", "Body")
    delivered.mark_thread_delivered!(@subject.id, by: @viewer)

    MessageDirectionConcern::FOLDERS.each do |folder|
      get hq_messages_path(@subject, folder:), as: :turbo_stream

      assert_response :success, "the #{folder} folder should answer a turbo stream"
      assert_no_match "Switch to Person Manage", response.body,
                      "the #{folder} turbo stream must not carry the shell chrome"
    end

    get hq_messages_path(@subject, folder: PersonMessage::FOLDER_UNDELIVERED), as: :turbo_stream
    assert_select "turbo-stream[target=messages-folder-selector] template #messages-unread-count", text: "1"
    assert_select "turbo-stream[target=messages-conversation-list] template a.review-line", count: 1
    assert_select "turbo-stream[target=messages-conversation-list] template a.review-line[data-review-id='#{undelivered.id}']"

    get hq_messages_path(@subject, folder: PersonMessage::FOLDER_UNREAD), as: :turbo_stream
    assert_response :success
    assert_select "turbo-stream[target=messages-folder-selector] template a[role=tab][aria-selected=true]", text: "Inbox"
  end

  # Accept: */* renders the HTML branch but reports request.format == Mime::ALL,
  # so a shell guard written as `if request.format.html?` skips the shell and
  # the page 500s on nil @banners. Anything without an Accept header hits this.
  test "index still renders the shell for a wildcard accept header" do
    get hq_messages_path(@subject), headers: { "Accept" => "*/*" }

    assert_response :success
    assert_match "Switch to Person Manage", response.body
  end

  test "an invalid direction redirects inside the hq namespace" do
    get new_hq_message_path(@subject)

    assert_redirected_to hq_messages_path(@subject)
    assert_match(/Unknown message direction/, flash[:error])
  end

  test "a thread the person does not participate in redirects inside the hq namespace" do
    message = create_message(@other, @viewer, "Private", "Not the subject's thread")

    get hq_message_path(@subject, message)

    assert_redirected_to hq_messages_path(@subject)
  end

  # --- Shared behaviour, mounted in a second namespace ---------------------------

  test "opening a message does not change the person's read state" do
    message = create_message(@other, @subject, "Unread Subject", "Body")
    assert_not message.thread_read?(@subject.id)

    get hq_message_path(@subject, message)

    assert_response :success
    assert_not message.reload.thread_read?(@subject.id)
  end

  test "mark delivered and unmark delivered update delivery without touching read state or the entry warning" do
    message = create_message(@other, @subject, "Deliver Me", "Body")
    delivered_at = Time.zone.local(2026, 8, 30, 14, 2, 0)
    unread_before = PersonMessage.count_unread(@subject.id)

    travel_to(delivered_at) do
      post mark_delivered_hq_message_path(@subject, message), params: { shown_through: message.id }, as: :turbo_stream
    end

    assert_response :success
    assert_nil session[:hq_warned_person_id], "marking must not consume the entry warning"
    member = message.reload.member(@subject.id)
    assert_equal message.id, member.last_delivered_message_id
    assert_equal delivered_at, member.delivered_at
    assert_equal @viewer.id, member.delivered_by_person_id
    assert_nil member.last_read_message_id
    assert_equal unread_before, PersonMessage.count_unread(@subject.id)
    assert_match "Message marked as delivered.", response.body
    assert_select "turbo-stream[target=messages-panel-header] template form#messages-delivered button",
                  text: /Unmark As Delivered/
    assert_select "turbo-stream[target=messages-panel-header] template",
                  text: /Delivered Sun Aug 30 @ 14:02 by #{Regexp.escape(@viewer.callsign)}/
    assert_select "turbo-stream[target=messages-folder-selector] template #messages-unread-count[hidden]", text: "0"
    assert_select "turbo-stream[target=#{ActionView::RecordIdentifier.dom_id(message, :card)}] template article[data-unread]",
                  count: 0

    delete unmark_delivered_hq_message_path(@subject, message), as: :turbo_stream

    assert_response :success
    assert_nil session[:hq_warned_person_id], "unmarking must not consume the entry warning"
    member.reload
    assert_nil member.last_delivered_message_id
    assert_nil member.delivered_at
    assert_nil member.delivered_by_person_id
    assert_nil member.last_read_message_id
    assert_equal unread_before, PersonMessage.count_unread(@subject.id)
    assert_match "Message marked as not delivered.", response.body
    assert_select "turbo-stream[target=messages-panel-header] template form#messages-delivered button",
                  text: /Mark As Delivered/
    assert_select "turbo-stream[target=messages-folder-selector] template #messages-unread-count", text: "1"
    assert_select "turbo-stream[target=#{ActionView::RecordIdentifier.dom_id(message, :card)}] template article[data-unread] .badge",
                  text: "Undelivered"
  end

  test "mark delivered respects shown_through, refuses missing param, and warns on a just-expired broadcast" do
    message = create_message(@other, @subject, "Thread Top", "First")
    reply = PersonMessage.create!(message_type: PersonMessage::MESSAGE_TYPE_CONTACT, person_id: @subject.id,
                                  creator_person_id: @other.id, sender_person_id: @other.id,
                                  sender_type: PersonMessage::SENDER_TYPE_PERSON, subject: "Thread Top",
                                  body: "Later", reply_to: message)

    post mark_delivered_hq_message_path(@subject, message), as: :turbo_stream
    assert_response :bad_request
    assert_nil message.reload.member(@subject.id).last_delivered_message_id

    post mark_delivered_hq_message_path(@subject, message), params: { shown_through: message.id }, as: :turbo_stream
    assert_response :success
    assert_equal message.id, message.reload.member(@subject.id).last_delivered_message_id
    assert reply.reload.undelivered?(@subject.id)

    broadcast = PersonMessage.create!(person: @subject, creator_person: @viewer, message_from: "Ranger HQ",
                                      sender_type: PersonMessage::SENDER_TYPE_RBS, subject: "Expired",
                                      body: "Old.", expires_at: Current.time - 1.minute)
    get hq_message_path(@subject, broadcast), headers: { "Turbo-Frame" => "messages-pane" }
    assert_select "form#messages-delivered", count: 0

    post mark_delivered_hq_message_path(@subject, broadcast), params: { shown_through: broadcast.id }, as: :turbo_stream
    assert_response :success
    assert_match "There is nothing to deliver in this conversation.", response.body
    assert_nil broadcast.reload.member(@subject.id).last_delivered_message_id

    own_only = create_message(@subject, @other, "Sent Only", "Own message")
    get hq_message_path(@subject, own_only), headers: { "Turbo-Frame" => "messages-pane" }
    assert_select "form#messages-delivered", count: 0
  end

  test "a read but undelivered message on HQ has no chip, is not counted, and offers Mark As Delivered" do
    message = create_message(@other, @subject, "Read Already", "Body")
    message.mark_thread_read!(@subject.id)

    get hq_message_path(@subject, message), headers: { "Turbo-Frame" => "messages-pane" }
    assert_response :success
    assert_select "#messages-thread article[data-unread]", count: 0
    assert_select "#messages-panel-header form#messages-delivered button", text: /Mark As Delivered/
  end

  test "a viewer without HQ permission cannot mark delivery" do
    message = create_message(@other, @subject, "Protected", "Body")
    sign_in_as(@subject)

    post mark_delivered_hq_message_path(@viewer, message), params: { shown_through: message.id }, as: :turbo_stream
    assert_redirected_to me_root_path
    assert_nil message.reload.member(@subject.id).last_delivered_message_id
  end

  test "a selection marks delivered, undelivered, or archived for the person without the shell, and refuses read" do
    message = create_message(@other, @subject, "Tick Me", "Body")

    post mark_selected_hq_messages_path(@subject), params: { state: "delivered", ids: [message.id] }, as: :turbo_stream
    assert_response :success
    assert_equal "text/vnd.turbo-stream.html", response.media_type
    assert_match "1 conversation marked as delivered.", response.body
    assert message.reload.thread_delivered?(@subject.id)
    assert_not message.thread_read?(@subject.id)
    assert_nil session[:hq_warned_person_id]

    post mark_selected_hq_messages_path(@subject), params: { state: "undelivered", ids: [message.id] }, as: :turbo_stream
    assert_response :success
    assert_match "1 conversation marked as not delivered.", response.body
    assert_not message.reload.thread_delivered?(@subject.id)
    assert_nil session[:hq_warned_person_id]

    post mark_selected_hq_messages_path(@subject), params: { state: "read", ids: [message.id] }, as: :turbo_stream
    assert_response :bad_request
    assert_not message.reload.thread_read?(@subject.id)

    post mark_selected_hq_messages_path(@subject), params: { state: "archived", ids: [message.id] }, as: :turbo_stream
    assert_response :success
    assert_match "1 conversation archived.", response.body
    assert message.reload.archived?(@subject.id)
    assert_nil session[:hq_warned_person_id]
  end

  test "send-to creates a message to the person from the looked-up sender" do
    assert_difference -> { PersonMessage.count }, 1 do
      post hq_messages_path(@subject, direction: "to"),
           params: { message_form: { callsigns: [@other.callsign], subject: "Relay", body: "HQ window relay" } }
    end

    message = PersonMessage.order(:id).last
    assert_equal @subject.id, message.person_id
    assert_equal @other.id, message.sender_person_id
    assert_equal @viewer.id, message.creator_person_id
    assert_redirected_to hq_message_path(@subject, message)
  end

  test "the from me choice's form comes with the operator as its sender, and sends as them" do
    @viewer.update!(last_seen_at: 1.day.ago)

    get new_hq_message_path(@subject, direction: "to", from: "me")
    assert_response :success
    sender = css_select("#message_form_callsigns_chips input[name='message_form[callsigns][]']").sole["value"]

    assert_difference -> { PersonMessage.count }, 1 do
      post hq_messages_path(@subject, direction: "to"),
           params: { message_form: { callsigns: [sender], subject: "Hello", body: "From the window" } }
    end
    message = PersonMessage.order(:id).last
    assert_equal [@viewer.id, @subject.id], [message.sender_person_id, message.person_id]
  end

  test "send-from creates a message from the person to the looked-up recipient" do
    assert_difference -> { PersonMessage.count }, 1 do
      post hq_messages_path(@subject, direction: "from"),
           params: { message_form: { callsigns: [@other.callsign], subject: "Outbound", body: "Sent as the person" } }
    end

    message = PersonMessage.order(:id).last
    assert_equal @other.id, message.person_id
    assert_equal @subject.id, message.sender_person_id
    assert_redirected_to hq_message_path(@subject, message)
  end

  test "a message entered in someone else's name says who entered it, and one's own does not" do
    put_on_duty(@viewer, Position::HQ_WINDOW)
    post hq_messages_path(@subject, direction: "from"),
         params: { message_form: { callsigns: [@other.callsign], subject: "Outbound", body: "Sent as the person" } }
    relayed = PersonMessage.order(:id).last

    get hq_message_path(@subject, relayed)
    assert_select "##{dom_id(relayed, :card)}", text: /Entered by #{Regexp.escape(@viewer.callsign)} at HQ/

    own = create_message(@other, @subject, "Own", "Body")
    get hq_message_path(@subject, own)
    assert_select "##{dom_id(own, :card)}", text: /Entered by/, count: 0
  end

  test "a relay by someone not on duty at HQ names them without saying at HQ" do
    post hq_messages_path(@subject, direction: "from"),
         params: { message_form: { callsigns: [@other.callsign], subject: "Outbound", body: "Sent as the person" } }
    relayed = PersonMessage.order(:id).last

    get hq_message_path(@subject, relayed)
    assert_select "##{dom_id(relayed, :card)}", text: /Entered by #{Regexp.escape(@viewer.callsign)}/
    assert_select "##{dom_id(relayed, :card)}", text: /at HQ/, count: 0
  end

  test "reply in a thread is sent as the person" do
    message = create_message(@other, @subject, "Thread Top", "Body")

    post create_reply_hq_message_path(@subject, message),
         params: { message_reply_form: { reply: "Replying as the person" } }

    assert_redirected_to hq_message_path(@subject, message)
    reply = message.replies.reload.last
    assert_equal @subject.id, reply.sender_person_id
    assert_equal @other.id, reply.person_id
    assert_equal @viewer.id, reply.creator_person_id
  end

  # The turbo-stream-only actions skip load_hq_shell so they cannot consume the
  # once-per-person entry warning; this pins that they still answer.
  test "find recipient modal carries the direction" do
    get find_recipient_hq_messages_path(@subject, direction: "to"), as: :turbo_stream

    assert_response :success
    assert_match "Find Sender", response.body
    assert_match "direction=to", response.body
  end

  # A row's link loads the pane's frame alone; like the folder streams, that
  # request must not pay for the shell or consume the entry warning, while the
  # thread page itself still gets the shell.
  test "the pane frame request answers without the shell" do
    message = create_message(@other, @subject, "Framed", "Body")

    get hq_message_path(@subject, message), headers: { "Turbo-Frame" => "messages-pane" }

    assert_response :success
    assert_select "turbo-frame#messages-pane [data-review-id='#{message.id}']"
    assert_no_match "Switch to Person Manage", response.body
    assert_nil session[:hq_warned_person_id], "the frame request must not consume the entry warning"
    assert_not message.reload.thread_read?(@subject.id), "the frame request must not mark the person's thread read"
    # Replies land live in the person's view of the thread, and stay undelivered here.
    assert_select "turbo-frame#messages-pane turbo-cable-stream-source[signed-stream-name=?]",
                  Turbo::StreamsChannel.signed_stream_name([@subject, message, "hq"])
    assert_select "[data-controller~=thread-live]", count: 0
    assert_select "turbo-frame#messages-pane a", text: /Back to Messages/

    get hq_message_path(@subject, message)

    assert_response :success
    assert_match "Switch to Person Manage", response.body
    assert_equal @subject.id, session[:hq_warned_person_id]
    # A live reply replaces the row and the Unread count in the person's list here.
    assert_select "turbo-cable-stream-source[channel=MailboxStreamsChannel][signed-stream-name=?]",
                  Turbo::StreamsChannel.signed_stream_name([@subject, :messages, "hq"])
  end

  # Turbo submits a form accepting turbo-stream first, and the GET that follows
  # create's redirect keeps that Accept. The thread page has no stream answer,
  # so it renders the page, which needs the shell.
  test "sending from the HQ window lands on the thread page inside the shell" do
    turbo_accept = { "Accept" => "text/vnd.turbo-stream.html, text/html, application/xhtml+xml" }
    post hq_messages_path(@subject, direction: "to"),
         params: { message_form: { callsigns: [@other.callsign], subject: "Relay", body: "HQ window relay" } },
         headers: turbo_accept
    assert_response :redirect

    get response.location, headers: turbo_accept

    assert_response :success
    assert_match "Switch to Person Manage", response.body
  end

  test "the index keeps its shell whatever frame a request names" do
    get hq_messages_path(@subject), headers: { "Turbo-Frame" => "messages-pane" }

    assert_response :success
    assert_match "Switch to Person Manage", response.body
  end

  test "the thread page's list frame answers without the shell" do
    create_message(@other, @subject, "Listed", "Body")

    get hq_messages_path(@subject, folder: PersonMessage::FOLDER_INBOX),
        headers: { "Turbo-Frame" => "messages-conversation-list" }

    assert_response :success
    assert_select "turbo-frame#messages-conversation-list a.review-line"
    assert_no_match "Switch to Person Manage", response.body
    assert_nil session[:hq_warned_person_id]
  end

  # The hits are the person_message fixtures: the full-text index sees no row a test creates.
  test "a search of the person's mail answers the list frame without the shell" do
    owner = person(:inactive_ranger)

    get hq_messages_path(owner, q: "khaki"), headers: { "Turbo-Frame" => "messages-conversation-list" }

    assert_response :success
    assert_select "a.review-line", count: 1
    assert_select "a.review-line[href=?]",
                  hq_message_path(owner, person_message(:search_khaki_notes), folder: PersonMessage::FOLDER_INBOX, q: "khaki")
    assert_no_match "Switch to Person Manage", response.body
  end

  test "the search field's suggestions answer as JSON, without the shell" do
    owner = person(:inactive_ranger)

    get suggest_hq_messages_path(owner, q: "ran")
    assert_response :success
    assert_equal "application/json", response.media_type
    assert_equal %w[ran RANGER1], response.parsed_body["items"].pluck("value")
    assert_nil session[:hq_warned_person_id]
  end

  test "a thread that cannot be shown is refused in the pane, without the shell" do
    message = create_message(@other, @viewer, "Private", "Not the subject's thread")

    get hq_message_path(@subject, message), headers: { "Turbo-Frame" => "messages-pane" }

    assert_response :success
    assert_select "turbo-frame#messages-pane [role=status]", text: /Invalid message id/
    assert_no_match "Switch to Person Manage", response.body
  end

  test "a group thread the person is not in is refused inside the hq namespace" do
    top = create_group_thread(@other, @viewer)

    get hq_message_path(@subject, top)
    assert_redirected_to hq_messages_path(@subject)

    get hq_message_path(@subject, top), headers: { "Turbo-Frame" => "messages-pane" }
    assert_response :success
    assert_select "#messages-pane", text: /Invalid message id/
  end

  test "a reply from the HQ window in a group thread is the person's, to every other member" do
    top = create_group_thread(@other, @subject, @viewer)

    notified = capture_group_notifies do
      post create_reply_hq_message_path(@subject, top), params: { message_reply_form: { reply: "At the window" } }
    end

    reply = top.replies.reload.last
    assert_equal [@subject.id, @subject.id, @viewer.id], [reply.person_id, reply.sender_person_id, reply.creator_person_id]
    assert_equal [@other, @viewer].map(&:id).sort, notified.sort
    # Written as the person, it leaves their unread alone (ruling D3): they never read the thread.
    assert_nil top.member(@subject.id).reload.last_read_message_id
    assert_includes PersonMessage.unread_for_person(@subject.id), top
  end

  # --- Applicants (owner's ruling 2026-11-25) -----------------------------------

  test "an applicant's mailbox pages answer the notice in the shell, with no mail, redirect or toast" do
    message = create_message(@other, @subject, "Hidden Subject", "Body")

    [Person::PROSPECTIVE, Person::ALPHA].each do |status|
      @subject.update_columns(status:)

      [
        hq_messages_path(@subject),
        hq_message_path(@subject, message),
        hq_message_path(@subject, 0),
        new_hq_message_path(@subject, direction: "to"),
        new_hq_message_path(@subject, direction: "from")
      ].each do |path|
        get path

        assert_response :success, "#{path} should answer the notice in place for #{status}"
        assert_empty flash
        assert_select "[role=alert]", text: /Applicants are not allowed to send or receive messages\..*Mentor Shack/m
        # The status prints as stored.
        assert_select "[role=alert]", text: /#{Regexp.escape(@subject.callsign)}'s status is #{status}\./
        assert_select "[role=alert] a[href='mailto:#{EmailAddresses::MENTOR_CADRE}']"
        assert_select "[role=alert] a[href='mailto:#{EmailAddresses::VOLUNTEER_COORDINATORS_TEAM}']"
        assert_match "Switch to Person Manage", response.body
        assert_select "a[href^='#{new_hq_message_path(@subject)}']", false
        assert_no_match "Hidden Subject", response.body
      end
    end
  end

  test "an applicant's write is answered with the notice at 403 in the shell, and a lookup bare" do
    message = create_message(@other, @subject, "Thread Top", "Body")
    @subject.update_columns(status: Person::ALPHA)

    assert_no_difference "PersonMessage.count" do
      post hq_messages_path(@subject, direction: "from"),
           params: { message_form: { callsigns: [@other.callsign], subject: "Hi", body: "Body" } }
      assert_response :forbidden
      assert_select "[role=alert]", text: /Applicants are not allowed to send or receive messages\./
      assert_match "Switch to Person Manage", response.body

      post create_reply_hq_message_path(@subject, message), params: { message_reply_form: { reply: "Reply" } }
      assert_response :forbidden
    end

    post mark_selected_hq_messages_path(@subject), params: { state: "delivered", ids: [message.id] }, as: :turbo_stream
    assert_response :forbidden
    post mark_delivered_hq_message_path(@subject, message), params: { shown_through: message.id }, as: :turbo_stream
    assert_response :forbidden
    delete unmark_delivered_hq_message_path(@subject, message), as: :turbo_stream
    assert_response :forbidden
    assert_equal "text/html", response.media_type
    assert_nil message.reload.member(@subject.id).last_delivered_message_id
    assert_not message.thread_read?(@subject.id)

    get suggest_hq_messages_path(@subject, q: "ran")
    assert_response :forbidden
    assert_empty response.body
  end

  # The shell's loader sets the once-per-person entry warning as shown, so a
  # request that draws no shell must not run it.
  test "an applicant's frame request gets the notice in its frame, and leaves the entry warning unshown" do
    message = create_message(@other, @subject, "Thread Top", "Body")
    @subject.update_columns(status: Person::PROSPECTIVE)

    { hq_messages_path(@subject) => "messages-conversation-list",
      hq_message_path(@subject, message) => "messages-pane" }.each do |path, frame|
      get path, headers: { "Turbo-Frame" => frame }

      assert_response :success
      assert_select "turbo-frame##{frame} [role=alert]", text: /Applicants are not allowed/
      assert_no_match "Switch to Person Manage", response.body
    end

    post hq_messages_path(@subject, direction: "from"), headers: { "Turbo-Frame" => "messages-pane" },
                                                        params: { message_form: { callsigns: [@other.callsign], subject: "Hi", body: "Body" } }
    assert_response :forbidden
    assert_nil session[:hq_warned_person_id]
  end

  test "an applicant cannot be named as the sender or the recipient in someone else's mailbox" do
    @other.update_columns(status: Person::ALPHA)

    %w[to from].each do |direction|
      assert_no_difference "PersonMessage.count" do
        post hq_messages_path(@subject, direction:),
             params: { message_form: { callsigns: [@other.callsign], subject: "Hi", body: "Body" } }
      end
      assert_response :unprocessable_entity
      assert_select "#form-error-summary", text: /Person may not be messaged\./
    end
  end

  private

  def put_on_duty(person, position_id)
    position = Position.find_or_create_by!(id: position_id) do |p|
      p.title = "HQ Window"
      p.type = Position::TYPE_HQ
      p.active = true
    end
    Timesheet.create!(person_id: person.id, position_id: position.id, on_duty: 1.hour.ago,
                      additional_notes: "On duty at HQ.")
  end

  def create_message(sender, recipient, subject, body)
    PersonMessage.create!(
      message_type: PersonMessage::MESSAGE_TYPE_CONTACT,
      person_id: recipient.id,
      creator_person_id: sender.id,
      sender_person_id: sender.id,
      sender_type: PersonMessage::SENDER_TYPE_PERSON,
      subject: subject,
      body: body
    ).reload
  end
end
