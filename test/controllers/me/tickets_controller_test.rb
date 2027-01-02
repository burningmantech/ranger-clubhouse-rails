# frozen_string_literal: true

require "test_helper"

class Me::TicketsControllerTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
  include DomIdTestHelper
  include TrainingSlotTestHelper

  setup do
    sign_in_as(person(:active_ranger))
  end

  def person_event_for(who)
    PersonEvent.find_for_person_year(person(who).id, Current.year)
  end

  def create_lsd_items(person:, tickets: 1, vps: 1, status: AccessDocument::QUALIFIED,
                       delivery_method: AccessDocument::DELIVERY_NONE)
    created = []
    tickets.times do
      created << AccessDocument.create!(
        person:,
        type: AccessDocument::LSD,
        status:,
        delivery_method:,
        source_year: Current.year
      )
    end
    vps.times do
      created << AccessDocument.create!(
        person:,
        type: AccessDocument::VEHICLE_PASS_LSD,
        status:,
        delivery_method:,
        source_year: Current.year
      )
    end
    created
  end

  def set_lsd_settings
    Setting.find_or_create_by!(name: Setting::TAS_LSD_TICKET_COST).update!(value: "575")
    Setting.find_or_create_by!(name: Setting::TAS_LSD_VEHICLE_PASS_COST).update!(value: "150")
    Setting.find_or_create_by!(name: Setting::TAS_LSD_PAY_BY_DATE_TIME).update!(value: "#{Current.year}-07-22 18:00:00")
    Setting.find_or_create_by!(name: Setting::TICKET_MAIL_STANDARD_PRICE).update!(value: "20")
    Setting.find_or_create_by!(name: Setting::TICKET_MAIL_PRIORITY_PRICE).update!(value: "30")
    Setting.find_or_create_by!(name: Setting::TAS_SPECIAL_PRICE_TICKET_COST).update!(value: "250")
    Setting.find_or_create_by!(name: Setting::TAS_SPECIAL_PRICE_VEHICLE_PASS_COST).update!(value: "75")
    Setting.find_or_create_by!(name: Setting::TAS_PAY_BY_DATE_TIME).update!(value: "#{Current.year}-07-31 18:00:00")
    Setting.find_or_create_by!(name: Setting::TAS_SUBMIT_DATE).update!(value: "#{Current.year}-07-11 23:59:00")
    Setting.find_or_create_by!(name: Setting::TAS_BOX_OFFICE_OPEN_DATE).update!(value: "#{Current.year}-08-23 12:00:00")
    Setting.find_or_create_by!(name: Setting::TICKET_VENDOR_NAME).update!(value: "ShowClix")
    Setting.find_or_create_by!(name: Setting::TICKET_VENDOR_EMAIL).update!(value: "tickets@burningman.org")
    Rails.cache.clear
  end

  # --- Authorization -------------------------------------------------------

  test "index allows statuses not listed in except" do
    get me_tickets_url

    assert_response :success
  end

  test "index rejects statuses listed in except" do
    sign_out
    sign_in_as(person(:auditor_ranger))

    get me_tickets_url

    assert_redirected_to me_root_path
    assert_equal "You are not authorized to view the page.", flash[:error]
  end

  test "past prospective is blocked" do
    sign_out
    sign_in_as(person(:past_prospective_ranger))

    get me_tickets_url

    assert_redirected_to me_root_path
    assert_equal "You are not authorized to view the page.", flash[:error]
  end

  test "applicant sees the SAP-only hub" do
    sign_out
    sign_in_as(person(:prospective_ranger))

    get me_tickets_url

    assert_response :success
    assert_select "h1", text: /Setup Access Pass/
  end

  # --- Legacy routes -------------------------------------------------------

  test "all seven legacy section addresses redirect to /me/tickets" do
    %w[ticket gift vehicle-pass provisions sap sap-so review].each do |legacy|
      get "/me/tickets/#{legacy}"

      assert_redirected_to "/me/tickets", "GET /me/tickets/#{legacy} should redirect"
    end
  end

  # --- Session bookkeeping -------------------------------------------------

  test "visiting the hub stamps ticketing_last_visited_at without stamping ticketing_started_at" do
    assert_nil person_event_for(:active_ranger)&.ticketing_last_visited_at
    assert_nil person_event_for(:active_ranger)&.ticketing_started_at

    get me_tickets_url

    assert_response :success
    assert_not_nil person_event_for(:active_ranger).ticketing_last_visited_at
    assert_nil person_event_for(:active_ranger).ticketing_started_at
  end

  test "first write stamps ticketing_started_at" do
    assert_nil person_event_for(:active_ranger)&.ticketing_started_at

    patch me_tickets_document_status_url(access_document(:ar_spt).id),
          params: { status: "claimed", step: "ticket" }

    assert_not_nil person_event_for(:active_ranger).ticketing_started_at
  end

  test "reading summary and lsd leaves ticketing_started_at empty until the first write" do
    create_lsd_items(person: person(:active_ranger))
    assert_nil person_event_for(:active_ranger)&.ticketing_started_at

    get me_tickets_summary_url
    assert_response :success
    assert_nil person_event_for(:active_ranger)&.ticketing_started_at

    get me_tickets_lsd_url
    assert_response :success
    assert_nil person_event_for(:active_ranger)&.ticketing_started_at

    patch me_tickets_lsd_url, params: { choice: "ticket", step: "items" }
    assert_not_nil person_event_for(:active_ranger).ticketing_started_at
  end

  test "finish stamps ticketing_finished_at and redirects to summary once required steps are answered" do
    assert_nil person_event_for(:active_ranger)&.ticketing_finished_at
    access_document(:ar_staff_credential).update_column(:status, AccessDocument::CLAIMED)
    access_document(:ar_spt).update_column(:status, AccessDocument::BANKED)

    post me_tickets_finish_url, params: { confirm_entry_dates: "1" }

    assert_redirected_to me_tickets_summary_path
    assert_equal "Ticketing choices recorded.", flash[:notice]
    assert_not_nil person_event_for(:active_ranger).ticketing_finished_at
  end

  test "finish requires the entry dates checkbox when anybody has an entry date, and skips it otherwise" do
    access_document(:ar_staff_credential).update_columns(status: AccessDocument::CLAIMED,
                                                         access_date: Date.new(Current.year, 8, 16),
                                                         access_any_time: false)
    access_document(:ar_spt).update_column(:status, AccessDocument::BANKED)

    post me_tickets_finish_url

    assert_redirected_to me_tickets_summary_path
    assert_equal "Check the box about entry dates first.", flash[:alert]
    assert_nil person_event_for(:active_ranger)&.ticketing_finished_at

    post me_tickets_finish_url, params: { confirm_entry_dates: "1" }

    assert_redirected_to me_tickets_summary_path
    assert_not_nil person_event_for(:active_ranger).ticketing_finished_at

    # Without any entry date (banked tickets, no claimed SAP), no checkbox is required.
    person_event_for(:active_ranger).update_column(:ticketing_finished_at, nil)
    access_document(:ar_staff_credential).update_column(:status, AccessDocument::BANKED)
    access_document(:ar_sap).update_column(:status, AccessDocument::QUALIFIED)
    access_document(:ar_sapso).update_column(:status, AccessDocument::CANCELLED)

    post me_tickets_finish_url

    assert_redirected_to me_tickets_summary_path
    assert_not_nil person_event_for(:active_ranger).reload.ticketing_finished_at
  end

  test "finish is refused when required steps are missing and redirects to the first one" do
    post me_tickets_finish_url

    assert_redirected_to me_tickets_path(step: "ticket")
    assert_equal "Finish these first: Event Ticket.", flash[:alert]
    assert_nil person_event_for(:active_ranger)&.ticketing_finished_at

    access_document(:ar_spt).update_column(:status, AccessDocument::CLAIMED)
    access_document(:ar_staff_credential).update_column(:status, AccessDocument::BANKED)

    post me_tickets_finish_url

    assert_redirected_to me_tickets_path(step: "delivery")
    assert_equal "Finish these first: Delivery.", flash[:alert]
  end

  test "finished member hitting /me/tickets without step redirects to summary preserving flash, and step param opens claim page with Back to Summary" do
    access_document(:ar_staff_credential).update_column(:status, AccessDocument::CLAIMED)
    access_document(:ar_spt).update_column(:status, AccessDocument::BANKED)
    post me_tickets_finish_url, params: { confirm_entry_dates: "1" }

    get me_tickets_url
    assert_redirected_to me_tickets_summary_path

    # Claim page still opens when a step is requested, showing Back to Summary and every rail link.
    get me_tickets_url(step: "ticket")
    assert_response :success
    assert_select "a[href=?]", me_tickets_path(step: "pass")
    assert_select "a[href=?]", me_tickets_path(step: "provisions")
    assert_select "a[href=?]", me_tickets_path(step: "early")
    assert_select "a[href=?]", me_tickets_summary_path, text: /Back to Summary/
    assert_unique_dom_ids
  end

  test "claiming a ticket without delivery after confirming makes the order unfinished again" do
    access_document(:ar_staff_credential).update_column(:status, AccessDocument::CLAIMED)
    access_document(:ar_spt).update_column(:status, AccessDocument::BANKED)
    post me_tickets_finish_url, params: { confirm_entry_dates: "1" }

    # Switch to SPT with no delivery method chosen.
    patch me_tickets_document_status_url(access_document(:ar_spt).id),
          params: { status: "claimed", step: "ticket" }

    # /me/tickets without step no longer redirects to summary because Delivery is missing.
    get me_tickets_url
    assert_response :success
    assert_select ".rail-grid[data-ticket-steps-step-value='delivery']"

    # Summary shows warning callout and Check Your Choices heading again.
    get me_tickets_summary_url
    assert_response :success
    assert_select "h1", text: /Check Your Choices/
    assert_includes response.body, "Tickets and Vehicle Passes Still Need You"
    assert_select "a[href=?]", me_tickets_path(step: "delivery"), text: "Go to Tickets and Vehicle Passes"
    assert_includes response.body, "Still needed: Delivery."
  end

  # --- update_status -------------------------------------------------------

  test "update_status banks an owned ticket" do
    patch me_tickets_document_status_url(access_document(:ar_spt).id), params: { status: "banked" }

    assert_redirected_to me_tickets_path
    assert_equal "Special Price Ticket banked. Your Vehicle Pass was released.", flash[:notice]
    assert_equal AccessDocument::BANKED, access_document(:ar_spt).reload.status
  end

  test "update_status on another person's document is not found" do
    patch me_tickets_document_status_url(access_document(:ig_staff_credential).id), params: { status: "banked" }

    assert_response :not_found
  end

  test "update_status claiming with a delivery_method also sets delivery on the ticket and vehicle pass" do
    patch me_tickets_document_status_url(access_document(:ar_spt).id),
          params: { status: "claimed", delivery_method: "postal" }

    assert_redirected_to me_tickets_path
    spt = access_document(:ar_spt).reload
    assert_equal AccessDocument::CLAIMED, spt.status
    assert_equal AccessDocument::DELIVERY_POSTAL, spt.delivery_method
    assert_equal AccessDocument::DELIVERY_POSTAL, access_document(:ar_vp_sp).reload.delivery_method
  end

  test "update_status rejects an invalid delivery_method without claiming" do
    patch me_tickets_document_status_url(access_document(:ar_spt).id),
          params: { status: "claimed", delivery_method: "carrier_pigeon" }

    assert_redirected_to me_tickets_path
    assert_not_nil flash[:alert]
    assert_equal AccessDocument::QUALIFIED, access_document(:ar_spt).reload.status,
                 "an invalid delivery method must not claim the ticket"
  end

  test "update_status flashes on an illegal transition" do
    patch me_tickets_document_status_url(access_document(:ar_spt).id), params: { status: "qualified" }

    assert_redirected_to me_tickets_path
    assert_not_nil flash[:alert]
    assert_equal AccessDocument::QUALIFIED, access_document(:ar_spt).reload.status,
                 "the document should be unchanged"
  end

  test "update_status refuses claiming a qualified SO SAP directly" do
    qualified_so = AccessDocument.create!(
      person: person(:active_ranger),
      type: AccessDocument::SAPSO,
      status: AccessDocument::QUALIFIED,
      name: "Sam Okafor",
      delivery_method: AccessDocument::DELIVERY_EMAIL,
      source_year: Current.year
    )

    patch me_tickets_document_status_url(qualified_so.id), params: { status: "claimed", step: "early" }

    assert_redirected_to me_tickets_path(step: "early")
    assert_equal "SAPs for significant others are claimed on the Setup Access Passes step.", flash[:alert]
    assert_equal AccessDocument::QUALIFIED, qualified_so.reload.status
  end

  # --- update_sap_so -------------------------------------------------------

  test "update_sap_so creates a new SO SAP" do
    access_document(:ar_sap).update_column(:status, AccessDocument::CLAIMED)

    assert_difference -> { AccessDocument.so_sap_count(person(:active_ranger).id) }, 1 do
      patch me_tickets_sap_so_url, params: { names: [{ id: "new", name: "Second SO" }] }
    end

    assert_redirected_to me_tickets_path
    assert_equal "SAPs for significant others saved.", flash[:notice]
  end

  test "update_sap_so renames and claims an existing SO SAP" do
    access_document(:ar_sap).update_column(:status, AccessDocument::CLAIMED)

    patch me_tickets_sap_so_url, params: { names: [{ id: access_document(:ar_sapso).id, name: "Renamed SO" }] }

    assert_redirected_to me_tickets_path
    ar_sapso = access_document(:ar_sapso).reload
    assert_equal "Renamed SO", ar_sapso.name
    assert_equal AccessDocument::CLAIMED, ar_sapso.status
  end

  test "update_sap_so cancels an existing SO SAP when the name is blank" do
    patch me_tickets_sap_so_url, params: { names: [{ id: access_document(:ar_sapso).id, name: "" }] }

    assert_redirected_to me_tickets_path
    assert_equal AccessDocument::CANCELLED, access_document(:ar_sapso).reload.status
  end

  test "update_sap_so drops a row that is not a name and id pair" do
    assert_no_difference -> { AccessDocument.so_sap_count(person(:active_ranger).id) } do
      patch me_tickets_sap_so_url, params: "names[]=x"
    end

    assert_redirected_to me_tickets_path
  end

  test "update_sap_so ignores blank new slots" do
    assert_no_difference -> { AccessDocument.so_sap_count(person(:active_ranger).id) } do
      patch me_tickets_sap_so_url, params: { names: [{ id: "new", name: "" }] }
    end

    assert_redirected_to me_tickets_path
    assert_equal "SAPs for significant others saved.", flash[:notice]
    assert_nil flash[:alert]
  end

  test "update_sap_so renames an existing SO SAP alongside a blank new slot" do
    access_document(:ar_sap).update_column(:status, AccessDocument::CLAIMED)

    assert_no_difference -> { AccessDocument.so_sap_count(person(:active_ranger).id) } do
      patch me_tickets_sap_so_url,
            params: { names: [{ id: access_document(:ar_sapso).id, name: "Renamed SO" }, { id: "new", name: "" }] }
    end

    assert_redirected_to me_tickets_path
    assert_equal "Renamed SO", access_document(:ar_sapso).reload.name
    assert_nil flash[:alert]
  end

  test "update_sap_so rejects a new pass over the limit" do
    person(:ranger_with_custom_gender).update_column(:bpguid, "cg-bpguid")
    sign_out
    sign_in_as(person(:ranger_with_custom_gender))
    AccessDocument.create!(
      person: person(:ranger_with_custom_gender),
      type: AccessDocument::SAP,
      status: AccessDocument::CLAIMED,
      delivery_method: AccessDocument::DELIVERY_EMAIL,
      source_year: Current.year
    )

    assert_no_difference -> { AccessDocument.so_sap_count(person(:ranger_with_custom_gender).id) } do
      patch me_tickets_sap_so_url, params: { names: [{ id: "new", name: "Third SO" }] }
    end

    assert_redirected_to me_tickets_path
    assert_match(/exceed the limit/, flash[:alert])
  end

  test "update_sap_so refuses creating a new pass without early entry" do
    assert_no_difference -> { AccessDocument.so_sap_count(person(:active_ranger).id) } do
      patch me_tickets_sap_so_url, params: { names: [{ id: "new", name: "Second SO" }] }
    end

    assert_redirected_to me_tickets_path
    assert_equal "Claim your Setup Access Pass or Staff Credential first. SAPs for significant others need yours.",
                 flash[:alert]
  end

  test "update_sap_so refuses renaming an existing pass without early entry" do
    patch me_tickets_sap_so_url, params: { names: [{ id: access_document(:ar_sapso).id, name: "Renamed SO" }] }

    assert_redirected_to me_tickets_path
    assert_equal "Claim your Setup Access Pass or Staff Credential first. SAPs for significant others need yours.",
                 flash[:alert]
    assert_equal "Original SO", access_document(:ar_sapso).reload.name
  end

  test "update_sap_so refuses bringing back a cancelled SO SAP" do
    access_document(:ar_sap).update_column(:status, AccessDocument::CLAIMED)
    sapso = access_document(:ar_sapso)
    sapso.update_column(:status, AccessDocument::CANCELLED)

    patch me_tickets_sap_so_url, params: { names: [{ id: sapso.id, name: "Back Again" }] }

    assert_redirected_to me_tickets_path
    assert_equal "That pass can no longer be changed.", flash[:alert]
    assert_equal AccessDocument::CANCELLED, sapso.reload.status
    assert_equal "Original SO", sapso.name
  end

  test "update_sap_so refuses to mutate a document that is not a SO SAP" do
    ticket = access_document(:ar_spt)
    original_status = ticket.status

    patch me_tickets_sap_so_url, params: { names: [{ id: ticket.id, name: "" }] }

    assert_redirected_to me_tickets_path
    assert_not_nil flash[:alert]
    assert_equal original_status, ticket.reload.status,
                 "a non-SO-SAP document must not be cancelled through the SO SAP endpoint"
  end

  # --- update_provisions ---------------------------------------------------

  test "update_provisions claims earned provisions" do
    patch me_tickets_provisions_url, params: { status: "claimed" }

    assert_redirected_to me_tickets_path
    assert_equal "Provisions claimed.", flash[:notice]

    earned = provision(:ar_meals).reload
    assert_equal Provision::CLAIMED, earned.status
    assert_equal Current.year, earned.consumed_year
  end

  test "banking provisions keeps the step with Bank Provisions selected and claiming brings them back" do
    patch me_tickets_provisions_url, params: { status: "banked", step: "provisions" }
    assert_redirected_to me_tickets_path(step: "provisions")

    get me_tickets_url(step: "provisions")
    assert_response :success
    assert_select "#choice-provisions-claim[aria-pressed='false']"
    assert_select "#choice-provisions-bank[aria-pressed='true']"

    patch me_tickets_provisions_url, params: { status: "claimed", step: "provisions" }
    assert_redirected_to me_tickets_path(step: "provisions")
    assert_equal Provision::CLAIMED, provision(:ar_meals).reload.status

    get me_tickets_url(step: "provisions")
    assert_response :success
    assert_select "#choice-provisions-claim[aria-pressed='true']"
    assert_select "#choice-provisions-bank[aria-pressed='false']"
  end

  test "update_provisions leaves a shift radio provision alone" do
    shift = Provision.create!(person: person(:active_ranger), type: Provision::RADIO_SHIFT,
                              status: Provision::AVAILABLE, source_year: Current.year, expires_on: Current.year)
    access_document(:ar_staff_credential).update_column(:status, AccessDocument::CLAIMED)
    access_document(:ar_spt).update_column(:status, AccessDocument::BANKED)

    patch me_tickets_provisions_url, params: { status: "banked" }

    assert_redirected_to me_tickets_path
    assert_equal "Provisions banked.", flash[:notice]
    assert_equal Provision::BANKED, provision(:ar_meals).reload.status
    assert_equal Provision::AVAILABLE, shift.reload.status

    post me_tickets_finish_url, params: { confirm_entry_dates: "1" }
    get me_tickets_summary_url
    assert_select "section, div", text: /Radios for This Event\s+Additional Shift Radio/
  end

  test "a radio grant alone gives the member nothing to bank" do
    Provision.where(person: person(:active_ranger)).delete_all
    Provision.create!(person: person(:active_ranger), type: Provision::RADIO_SHIFT, item_count: 2,
                      status: Provision::AVAILABLE, source_year: Current.year)
    access_document(:ar_staff_credential).update_column(:status, AccessDocument::CLAIMED)
    access_document(:ar_spt).update_column(:status, AccessDocument::BANKED)

    get me_tickets_path(step: "provisions")

    assert_response :success
    assert_select "body", text: /Radios for This Event\s+2 Additional Shift Radios/
    assert_select "button", text: /Bank Provisions/, count: 0
  end

  test "update_provisions is rejected when the person has allocated provisions" do
    person(:ranger_with_custom_gender).update_column(:bpguid, "cg-bpguid")
    sign_out
    sign_in_as(person(:ranger_with_custom_gender))

    patch me_tickets_provisions_url, params: { status: "claimed" }

    assert_redirected_to me_tickets_path
    assert_not_nil flash[:alert]
    assert_equal Provision::AVAILABLE, provision(:cg_allocated_meals).reload.status,
                 "allocated provisions should be untouched"
  end

  # --- update_delivery -----------------------------------------------------

  test "update_delivery sets the method on the claimed SPT and its claimed SP vehicle pass only" do
    access_document(:ar_spt).update_column(:status, AccessDocument::CLAIMED)
    access_document(:ar_staff_credential).update_column(:status, AccessDocument::BANKED)
    access_document(:ar_vp_gift).update_columns(status: AccessDocument::QUALIFIED, delivery_method: AccessDocument::DELIVERY_NONE)
    lsd = AccessDocument.create!(
      person: person(:active_ranger),
      type: AccessDocument::LSD,
      status: AccessDocument::CLAIMED,
      delivery_method: AccessDocument::DELIVERY_WILL_CALL,
      source_year: Current.year
    )

    patch me_tickets_delivery_url, params: { delivery_method: "postal" }

    assert_redirected_to me_tickets_path
    assert_equal "Delivery saved.", flash[:notice]
    assert_equal AccessDocument::DELIVERY_POSTAL, access_document(:ar_spt).reload.delivery_method
    assert_equal AccessDocument::DELIVERY_POSTAL, access_document(:ar_vp_sp).reload.delivery_method
    assert_equal AccessDocument::DELIVERY_NONE, access_document(:ar_vp_gift).reload.delivery_method
    assert_equal AccessDocument::DELIVERY_WILL_CALL, access_document(:ar_staff_credential).reload.delivery_method
    assert_equal AccessDocument::DELIVERY_WILL_CALL, lsd.reload.delivery_method
  end

  test "update_delivery is refused when no SPT is claimed" do
    patch me_tickets_delivery_url, params: { delivery_method: "postal" }

    assert_redirected_to me_tickets_path
    assert_equal "Claim your Special Price Ticket first.", flash[:alert]
    assert_equal AccessDocument::DELIVERY_NONE, access_document(:ar_spt).reload.delivery_method
  end

  test "update_delivery is refused when a Staff Credential is claimed" do
    access_document(:ar_staff_credential).update_column(:status, AccessDocument::CLAIMED)

    patch me_tickets_delivery_url, params: { delivery_method: "postal" }

    assert_redirected_to me_tickets_path
    assert_equal "A Staff Credential is always picked up at Will Call.", flash[:alert]
    assert_equal AccessDocument::DELIVERY_WILL_CALL, access_document(:ar_staff_credential).reload.delivery_method
  end

  test "update_delivery with a document_id claims a single gift document and keeps the chosen delivery method" do
    patch me_tickets_delivery_url,
          params: { delivery_method: "will_call", document_id: access_document(:ar_gift).id }

    assert_redirected_to me_tickets_path
    gift = access_document(:ar_gift).reload
    assert_equal AccessDocument::CLAIMED, gift.status
    assert_equal AccessDocument::DELIVERY_WILL_CALL, gift.delivery_method
  end

  # --- Task Rail claim page (/me/tickets) ----------------------------------

  test "the open claim page shows the Task Rail, running total, and FAQs without duplicate DOM ids" do
    get me_tickets_url

    assert_response :success
    assert_select ".rail-grid[data-controller='ticket-steps']"
    assert_select "a[href=?]", me_tickets_path(step: "ticket")
    assert_select "#ticketing-help"
    assert_unique_dom_ids
  end

  test "an unknown step param falls back to the first needed or open step" do
    get me_tickets_url(step: "bogus")

    assert_response :success
    assert_select ".rail-grid[data-ticket-steps-step-value='ticket']"
  end

  test "writes keep the step param in the redirect and toast side effects" do
    access_document(:ar_spt).update_column(:status, AccessDocument::CLAIMED)
    access_document(:ar_vp_sp).update_column(:status, AccessDocument::CLAIMED)
    access_document(:ar_vp_gift).update_column(:status, AccessDocument::QUALIFIED)

    patch me_tickets_document_status_url(access_document(:ar_staff_credential).id),
          params: { status: "claimed", step: "ticket" }

    assert_redirected_to me_tickets_path(step: "ticket")
    assert_equal "Staff Credential claimed. Your Special Price Ticket is banked. Your Vehicle Pass was released.",
                 flash[:notice]
  end

  test "bank_tickets banks all regular tickets in one transaction with sentence-case toast" do
    patch me_tickets_bank_url, params: { step: "ticket" }

    assert_redirected_to me_tickets_path(step: "ticket")
    assert_equal "All tickets banked. Your Vehicle Pass was released.", flash[:notice]
    assert_equal AccessDocument::BANKED, access_document(:ar_spt).reload.status
    assert_equal AccessDocument::BANKED, access_document(:ar_staff_credential).reload.status
    assert_equal AccessDocument::QUALIFIED, access_document(:ar_vp_sp).reload.status
    assert_equal AccessDocument::QUALIFIED, access_document(:ar_vp_gift).reload.status
  end

  test "bank_tickets uses singular sentence-case notice for one ticket and is idempotent when already banked" do
    access_document(:ar_staff_credential).delete
    access_document(:ar_vp_sp).update_column(:status, AccessDocument::QUALIFIED)
    access_document(:ar_vp_gift).update_column(:status, AccessDocument::QUALIFIED)

    patch me_tickets_bank_url, params: { step: "ticket" }
    assert_equal "Ticket banked.", flash[:notice]

    patch me_tickets_bank_url, params: { step: "ticket" }
    assert_redirected_to me_tickets_path(step: "ticket")
    assert_equal "Ticket banked.", flash[:notice]
  end

  test "naming a qualified SAPSO assigns the default SO SAP date when blank" do
    Setting.find_or_create_by!(name: Setting::TAS_DEFAULT_SOSAP_DATE).update!(value: "#{Current.year}-08-26")
    access_document(:ar_sap).update_column(:status, AccessDocument::CLAIMED)
    sapso = access_document(:ar_sapso)
    sapso.update_columns(status: AccessDocument::QUALIFIED, access_date: nil, access_any_time: false)

    patch me_tickets_sap_so_url, params: { step: "early", names: [{ id: sapso.id, name: "Sam Okafor" }] }

    assert_redirected_to me_tickets_path(step: "early")
    assert_equal "SAPs for significant others saved.", flash[:notice]
    sapso.reload
    assert_equal AccessDocument::CLAIMED, sapso.status
    assert_equal Date.new(Current.year, 8, 26), sapso.access_date.to_date
  end

  test "every step renders its states cleanly with unique DOM ids and neutral wording" do
    # 1. Ticket: multiple active tickets
    get me_tickets_url(step: "ticket")
    assert_response :success
    assert_includes response.body, "You have more than one ticket. Which one will you use this year?"
    assert_unique_dom_ids
    assert_neutral_wording

    # Ticket: expiring this year warns on bank card; nil expiry omits expiry text
    access_document(:ar_staff_credential).delete
    access_document(:ar_spt).update_column(:expiry_date, Date.new(Current.year, 9, 15))
    get me_tickets_url(step: "ticket")
    assert_includes response.body, "Special Price Ticket expires this year. Banking it means losing it."
    access_document(:ar_spt).update_column(:expiry_date, nil)
    get me_tickets_url(step: "ticket")
    assert_no_match(/use it by September/i, response.body)
    assert_no_match(/expires this year/i, response.body)

    # Ticket: submitted -> heading printed once (not duplicated as callout title)
    access_document(:ar_spt).update_column(:status, AccessDocument::SUBMITTED)
    get me_tickets_url(step: "ticket")
    assert_equal 1, response.body.scan("Your Ticket Is Locked In").size
    assert_neutral_wording

    # Ticket: none earned -> heading printed once, credits not doubled ("credits credits")
    access_document(:ar_spt).delete
    get me_tickets_url(step: "ticket")
    assert_equal 1, response.body.scan("No Ranger Ticket to Claim This Year").size
    assert_includes response.body, "You earned zero credits last event."
    assert_no_match(/credits credits/i, response.body)

    # Recreate SPT for pass/delivery checks
    spt = AccessDocument.create!(
      person: person(:active_ranger),
      type: AccessDocument::SPT,
      status: AccessDocument::QUALIFIED,
      delivery_method: AccessDocument::DELIVERY_NONE,
      source_year: Current.year,
      expiry_date: Date.new(Current.year + 2, 9, 15)
    )

    # 2. Pass: locked (no ticket claimed)
    access_document(:ar_vp_sp).update_column(:status, AccessDocument::QUALIFIED)
    access_document(:ar_vp_gift).update_column(:status, AccessDocument::QUALIFIED)
    get me_tickets_url(step: "pass")
    assert_includes response.body, "Your Vehicle Pass unlocks once you claim your event ticket."
    assert_neutral_wording

    # Pass: open with claimed SPT
    spt.update_column(:status, AccessDocument::CLAIMED)
    get me_tickets_url(step: "pass")
    assert_includes response.body, "Do you need a Vehicle Pass?"
    assert_includes response.body, "Arriving Early Together?"
    assert_includes response.body, "You do not need a Vehicle Pass."
    assert_unique_dom_ids
    assert_neutral_wording

    # Pass: none issued -> heading printed once
    AccessDocument.where(person_id: person(:active_ranger).id,
                         type: [AccessDocument::VEHICLE_PASS_SP, AccessDocument::VEHICLE_PASS_GIFT]).delete_all
    get me_tickets_url(step: "pass")
    assert_equal 1, response.body.scan("No Vehicle Pass This Year").size
    assert_includes response.body, "You didn't qualify for a Vehicle Pass this year."

    # 3. Delivery: SPT options
    get me_tickets_url(step: "delivery")
    assert_includes response.body, "How will your ticket reach you?"
    assert_includes response.body, "Will Call Pickup"
    assert_includes response.body, "USPS Standard Mail"
    assert_includes response.body, "USPS Priority Mail"
    assert_unique_dom_ids
    assert_neutral_wording

    # 4. Provisions: earned bankable
    get me_tickets_url(step: "provisions")
    assert_includes response.body, "Will you use your provisions this year, or save them?"
    assert_includes response.body, "Use Provisions"
    assert_includes response.body, "Bank Provisions"
    assert_unique_dom_ids
    assert_neutral_wording

    # 5. Gift ticket: never claimed says "You can still claim it until ticketing closes."
    get me_tickets_url(step: "gift")
    assert_includes response.body, "Do you want your Gift Ticket, and how will it reach you?"
    assert_includes response.body, "Claim: Will Call Pickup"
    assert_includes response.body, "You can still claim it until ticketing closes."
    assert_unique_dom_ids
    assert_neutral_wording
  end

  test "early step shows owner words, entry panel rules, missing-date contact text, and SO confirm names" do
    Setting.find_or_create_by!(name: Setting::TAS_DEFAULT_SOSAP_DATE).update!(value: "#{Current.year}-08-26")
    sc = access_document(:ar_staff_credential)
    sap = access_document(:ar_sap)
    so = access_document(:ar_sapso)

    # Own SC date missing -> contact callout
    sc.update_columns(status: AccessDocument::CLAIMED, access_date: nil, access_any_time: false)
    access_document(:ar_spt).update_column(:status, AccessDocument::BANKED)
    so.update_columns(status: AccessDocument::CLAIMED, name: "Sam Okafor", access_date: Date.new(Current.year, 8, 26))
    get me_tickets_url(step: "early")
    assert_includes response.body, "Your Staff Credential is claimed, but its entry date is missing."
    assert_includes response.body, "camping with you"
    assert_includes response.body, "Children under 12"
    assert_neutral_wording

    # Own SC earlier than SO -> shows Wait until SO date
    sc.update_columns(access_date: Date.new(Current.year, 8, 16))
    get me_tickets_url(step: "early")
    assert_includes response.body, "No Entry Before These Dates"
    assert_includes response.body, "Arriving together? Wait until"
    assert_includes response.body, "Sam Okafor"
    assert_includes response.body, "even if your own date is earlier."
    assert_unique_dom_ids

    # Ticket step carries confirm naming SO when banking SC would end early entry
    get me_tickets_url(step: "ticket")
    assert_select "form[data-turbo-confirm*='Sam Okafor']"

    # Own SAP matches SO date -> no Wait until line; No Early Entry confirms with both names
    sc.update_column(:status, AccessDocument::BANKED)
    sap.update_columns(status: AccessDocument::CLAIMED, access_date: Date.new(Current.year, 8, 26), access_any_time: false)
    AccessDocument.create!(
      person: person(:active_ranger),
      type: AccessDocument::SAPSO,
      status: AccessDocument::CLAIMED,
      name: "Kim Lee",
      access_date: Date.new(Current.year, 8, 26),
      delivery_method: AccessDocument::DELIVERY_EMAIL,
      source_year: Current.year
    )
    get me_tickets_url(step: "early")
    assert_includes response.body, "No Entry Before These Dates"
    assert_no_match(/Arriving together\? Wait until/, response.body)
    assert_select "form[data-turbo-confirm=?]",
                  "Release your Setup Access Pass? This also removes the SAPs for Sam Okafor and Kim Lee."
    assert_neutral_wording

    # Both any time -> no Wait until line, entry panel prints capitalized "Any time",
    # and prose uses entry_rule ("Enter any time", "At Staff Credentialing, any time.",
    # "Pick up at Staff Credentialing any time.") without "on or after any time".
    sap.update_columns(access_date: nil, access_any_time: true)
    AccessDocument.where(person: person(:active_ranger), type: AccessDocument::SAPSO).update_all(access_date: nil, access_any_time: true)
    get me_tickets_url(step: "early")
    assert_no_match(/Arriving together\? Wait until/, response.body)
    assert_no_match(/on or after any time/i, response.body)
    assert_includes response.body, "Enter any time."
    assert_select ".entry-dates dd", text: "Any time"

    sc.update_columns(status: AccessDocument::CLAIMED, access_date: nil, access_any_time: true)
    access_document(:ar_spt).update_column(:status, AccessDocument::BANKED)
    get me_tickets_url(step: "delivery")
    assert_includes response.body, "At Staff Credentialing, any time."
    assert_no_match(/on or after any time/i, response.body)

    post me_tickets_finish_url
    get me_tickets_summary_url
    assert_includes response.body, "Pick up at Staff Credentialing any time."
    assert_includes response.body, "Enter any time"
    assert_no_match(/on or after any time/i, response.body)
    assert_select ".entry-dates dd", text: "Any time"

    # SO missing date -> contact text inside entry panel
    sc.update_column(:status, AccessDocument::BANKED)
    AccessDocument.where(person: person(:active_ranger), type: AccessDocument::SAPSO).update_all(access_date: nil, access_any_time: false)
    get me_tickets_url(step: "early")
    assert_includes response.body, "No entry date on file. Contact the Ranger Ticketing Team."
  end

  test "early step pre-fills qualified and claimed SO SAPs, keeps one instruction list, and removes qualified ones" do
    Setting.find_or_create_by!(name: Setting::TAS_SAPSO_MAX).update!(value: "3")
    Rails.cache.clear
    access_document(:ar_sap).update_columns(status: AccessDocument::CLAIMED, access_date: Date.new(Current.year, 8, 26))
    claimed_so = access_document(:ar_sapso)
    claimed_so.update_columns(status: AccessDocument::CLAIMED, name: "Original SO", access_date: Date.new(Current.year, 8, 26))
    qualified_so = AccessDocument.create!(
      person: person(:active_ranger),
      type: AccessDocument::SAPSO,
      status: AccessDocument::QUALIFIED,
      name: "Sam Okafor",
      access_date: Date.new(Current.year, 8, 27),
      delivery_method: AccessDocument::DELIVERY_EMAIL,
      source_year: Current.year
    )

    get me_tickets_url(step: "early")
    assert_response :success
    assert_unique_dom_ids
    assert_neutral_wording

    # Instructions are one list inside the stage, with none inside the fieldset.
    assert_select ".rail-stage .instruction-list", count: 1
    assert_select "fieldset .instruction-list", count: 0
    assert_select "fieldset p", count: 0

    # Rail shows the unclaimed SO count.
    assert_select "a[data-step='early']", text: /1 other not claimed/

    # Both records fill their slots with right values, ids, and "(not claimed yet)" only on the qualified one.
    assert_select "form[action='#{me_tickets_sap_so_path}'] input[type='hidden'][name='names[][id]'][value='#{claimed_so.id}']", count: 1
    assert_select "form[action='#{me_tickets_sap_so_path}'] input[type='hidden'][name='names[][id]'][value='#{qualified_so.id}']", count: 1
    assert_select "input[name='names[][name]'][value='Original SO']", count: 1
    assert_select "input[name='names[][name]'][value='Sam Okafor']", count: 1
    assert_select "label", text: "Person 1: Legal First and Last Name"
    assert_select "label", text: "Person 2: Legal First and Last Name (not claimed yet)"
    assert_select "input[type='submit'][value='Claim SAPs']", count: 1

    # Remove on a qualified SO SAP cancels it, turning the submit button into "Save Names".
    patch me_tickets_sap_so_url, params: { step: "early", names: [{ id: qualified_so.id, name: "" }] }
    assert_redirected_to me_tickets_path(step: "early")
    assert_equal "SAPs for significant others saved.", flash[:notice]
    assert_equal AccessDocument::CANCELLED, qualified_so.reload.status
    assert_equal AccessDocument::CLAIMED, claimed_so.reload.status

    follow_redirect!
    assert_select "input[type='submit'][value='Save Names']", count: 1
    assert_select "label", text: /\(not claimed yet\)/, count: 0
  end

  test "submitting three qualified SO SAPs at max 3 claims all three without creating rows or losing dates" do
    Setting.find_or_create_by!(name: Setting::TAS_SAPSO_MAX).update!(value: "3")
    Rails.cache.clear
    access_document(:ar_sap).update_columns(status: AccessDocument::CLAIMED, access_date: Date.new(Current.year, 8, 25))
    AccessDocument.where(person: person(:active_ranger), type: AccessDocument::SAPSO).delete_all

    dates = [Date.new(Current.year, 8, 25), Date.new(Current.year, 8, 26), Date.new(Current.year, 8, 27)]
    records = [
      ["Sam Okafor", dates[0]],
      ["Kim Lee", dates[1]],
      ["Alex Rivera", dates[2]]
    ].map do |name, date|
      AccessDocument.create!(
        person: person(:active_ranger),
        type: AccessDocument::SAPSO,
        status: AccessDocument::QUALIFIED,
        name:,
        access_date: date,
        delivery_method: AccessDocument::DELIVERY_EMAIL,
        source_year: Current.year
      )
    end

    get me_tickets_url(step: "early")
    assert_response :success
    assert_select "input[type='submit'][value='Claim SAPs']", count: 1
    records.each do |rec|
      assert_select "input[type='hidden'][name='names[][id]'][value='#{rec.id}']"
      assert_select "input[name='names[][name]'][value='#{rec.name}']"
    end

    submitted_names = records.map { |rec| { id: rec.id, name: rec.name } }
    assert_no_difference -> { AccessDocument.where(person: person(:active_ranger), type: AccessDocument::SAPSO).count } do
      patch me_tickets_sap_so_url, params: { step: "early", names: submitted_names }
    end

    assert_redirected_to me_tickets_path(step: "early")
    assert_equal "SAPs for significant others saved.", flash[:notice]
    records.zip(dates).each do |rec, expected_date|
      rec.reload
      assert_equal AccessDocument::CLAIMED, rec.status
      assert_equal expected_date, rec.access_date.to_date
    end
    assert_equal ["Sam Okafor", "Kim Lee", "Alex Rivera"], records.map(&:name)
  end

  test "summary lists unclaimed SO SAPs under Not Claimed when own early entry is claimed" do
    access_document(:ar_staff_credential).update_columns(status: AccessDocument::CLAIMED, access_date: Date.new(Current.year, 8, 16))
    access_document(:ar_spt).update_column(:status, AccessDocument::BANKED)
    AccessDocument.where(person: person(:active_ranger), type: AccessDocument::SAPSO).delete_all
    AccessDocument.create!(
      person: person(:active_ranger),
      type: AccessDocument::SAPSO,
      status: AccessDocument::QUALIFIED,
      name: "Sam Okafor",
      delivery_method: AccessDocument::DELIVERY_EMAIL,
      source_year: Current.year
    )
    AccessDocument.create!(
      person: person(:active_ranger),
      type: AccessDocument::SAPSO,
      status: AccessDocument::QUALIFIED,
      name: "",
      delivery_method: AccessDocument::DELIVERY_EMAIL,
      source_year: Current.year
    )

    get me_tickets_summary_url
    assert_response :success
    unclaimed_section = css_select("section").find { |s| s.text.include?("Not Claimed") }
    assert_not_nil unclaimed_section
    assert_includes unclaimed_section.text, "SAP for Sam Okafor"
    assert_includes unclaimed_section.text, "SAP for a significant other"
    assert_includes unclaimed_section.text, "They can't enter early"
    assert_select unclaimed_section, "a[href=?]", me_tickets_path(step: "early")
  end

  test "provisions step shows allocated notice and expiring-this-year warning" do
    provision(:ar_meals).update_column(:expires_on, Date.new(Current.year, 9, 15))
    get me_tickets_url(step: "provisions")
    assert_includes response.body, "expires this year. Banking it means losing it."
    assert_neutral_wording

    person(:ranger_with_custom_gender).update_column(:bpguid, "cg-bpguid")
    sign_out
    sign_in_as(person(:ranger_with_custom_gender))
    get me_tickets_url(step: "provisions")
    assert_includes response.body, "Your provisions are set for this event."
    assert_includes response.body, "Allocated provisions are only good for this year's event."
    assert_includes response.body, "This event only"
    assert_neutral_wording
  end

  # --- LSD page and actions (/me/tickets/lsd) ------------------------------

  test "lsd redirects to /me/tickets when the member has no LSD items" do
    get me_tickets_lsd_url

    assert_redirected_to me_tickets_path
  end

  test "claim page shows Go to LSD Items link only while the LSD order is unfinished" do
    set_lsd_settings
    lsd_ticket, lsd_vp = create_lsd_items(person: person(:active_ranger))

    get me_tickets_url
    assert_response :success
    assert_select "a[href=?]", me_tickets_lsd_path, text: "Go to LSD Items"

    # Finish LSD order -> callout disappears on claim page.
    lsd_ticket.update_columns(status: AccessDocument::CLAIMED, delivery_method: AccessDocument::DELIVERY_WILL_CALL)
    lsd_vp.update_columns(status: AccessDocument::CLAIMED, delivery_method: AccessDocument::DELIVERY_WILL_CALL)
    post me_tickets_lsd_finish_url
    assert_redirected_to me_tickets_summary_path

    get me_tickets_url(step: "ticket")
    assert_select "a[href=?]", me_tickets_lsd_path, count: 0
  end

  test "lsd actions handle both, one, delivery carryover, none, delivery update, and finish" do
    set_lsd_settings
    lsd_ticket, lsd_vp = create_lsd_items(person: person(:active_ranger))

    # Page renders cleanly with items step and link back to Tickets and Vehicle Passes.
    get me_tickets_lsd_url
    assert_response :success
    assert_select "h1", text: /Late Season Directed \(LSD\) Items/
    assert_select "a[href=?]", me_tickets_path, text: "Go to Tickets and Vehicle Passes"
    assert_includes response.body, "LSD Ticket $575"
    assert_includes response.body, "Vehicle Pass $150"
    assert_unique_dom_ids
    assert_neutral_wording

    # Finish is refused before choosing items.
    post me_tickets_lsd_finish_url
    assert_redirected_to me_tickets_lsd_path(step: "items")
    assert_equal "Finish these first: Your LSD Items.", flash[:alert]

    # Delivery update is refused while nothing is claimed.
    patch me_tickets_lsd_delivery_url, params: { delivery_method: "postal", step: "delivery" }
    assert_redirected_to me_tickets_lsd_path(step: "delivery")
    assert_equal "Claim your LSD items first.", flash[:alert]

    # Choose Ticket Only -> claims ticket, leaves VP qualified.
    patch me_tickets_lsd_url, params: { choice: "ticket", step: "items" }
    assert_redirected_to me_tickets_lsd_path(step: "items")
    assert_equal AccessDocument::CLAIMED, lsd_ticket.reload.status
    assert_equal AccessDocument::QUALIFIED, lsd_vp.reload.status

    # Finish is refused while delivery is missing.
    post me_tickets_lsd_finish_url
    assert_redirected_to me_tickets_lsd_path(step: "delivery")
    assert_equal "Finish these first: Delivery.", flash[:alert]

    # Choose delivery -> touches claimed LSD item only, leaves qualified VP and Ranger SPT alone.
    patch me_tickets_lsd_delivery_url, params: { delivery_method: "postal", step: "delivery" }
    assert_redirected_to me_tickets_lsd_path(step: "delivery")
    assert_equal "Delivery saved.", flash[:notice]
    assert_equal AccessDocument::DELIVERY_POSTAL, lsd_ticket.reload.delivery_method
    assert_equal AccessDocument::DELIVERY_NONE, lsd_vp.reload.delivery_method
    assert_equal AccessDocument::DELIVERY_NONE, access_document(:ar_spt).reload.delivery_method

    # Switching to Both claims the VP and carries over the already-claimed ticket's delivery method.
    patch me_tickets_lsd_url, params: { choice: "both", step: "items" }
    assert_equal AccessDocument::CLAIMED, lsd_ticket.reload.status
    assert_equal AccessDocument::CLAIMED, lsd_vp.reload.status
    assert_equal AccessDocument::DELIVERY_POSTAL, lsd_vp.delivery_method

    # Delivery step renders cleanly.
    get me_tickets_lsd_url(step: "delivery")
    assert_response :success
    assert_includes response.body, "How will your LSD items reach you?"
    assert_unique_dom_ids
    assert_neutral_wording

    # Finish LSD stamps ticketing_lsd_finished_at and goes to summary.
    post me_tickets_lsd_finish_url
    assert_redirected_to me_tickets_summary_path
    assert_equal "LSD choices recorded.", flash[:notice]
    assert_not_nil person_event_for(:active_ranger).ticketing_lsd_finished_at

    # Choosing None releases all LSD items and stamps ticketing_lsd_finished_at.
    person_event_for(:active_ranger).update_column(:ticketing_lsd_finished_at, nil)
    patch me_tickets_lsd_url, params: { choice: "none", step: "items" }
    assert_equal AccessDocument::QUALIFIED, lsd_ticket.reload.status
    assert_equal AccessDocument::QUALIFIED, lsd_vp.reload.status
    assert_not_nil person_event_for(:active_ranger).reload.ticketing_lsd_finished_at
  end

  test "lsd page with a Vehicle Pass alone offers Vehicle Pass Only and claims it" do
    set_lsd_settings
    vp = create_lsd_items(person: person(:active_ranger), tickets: 0, vps: 1).sole

    get me_tickets_lsd_url
    assert_response :success
    assert_includes response.body, "Vehicle Pass Only"
    assert_includes response.body, "One pass lets one vehicle into the event."
    assert_no_match(/Ticket and Vehicle Pass/, response.body)
    assert_neutral_wording

    patch me_tickets_lsd_url, params: { choice: "pass", step: "items" }
    assert_equal AccessDocument::CLAIMED, vp.reload.status
  end

  # --- Summary page (/me/tickets/summary) ----------------------------------

  test "summary before and after confirming shows receipts, change links to real steps, banked and unclaimed lists" do
    set_lsd_settings
    access_document(:ar_spt).update_columns(status: AccessDocument::CLAIMED, delivery_method: AccessDocument::DELIVERY_PRIORITY)
    access_document(:ar_staff_credential).update_column(:status, AccessDocument::BANKED)
    access_document(:ar_vp_sp).update_columns(status: AccessDocument::CLAIMED, delivery_method: AccessDocument::DELIVERY_PRIORITY)
    access_document(:ar_vp_gift).update_column(:status, AccessDocument::QUALIFIED)
    access_document(:ar_sap).update_columns(status: AccessDocument::CLAIMED, access_date: Date.new(Current.year, 8, 26))
    access_document(:ar_sapso).update_columns(status: AccessDocument::CLAIMED, name: "Sam Okafor", access_date: Date.new(Current.year, 8, 26))
    lsd_t, lsd_vp = create_lsd_items(person: person(:active_ranger), status: AccessDocument::CLAIMED, delivery_method: AccessDocument::DELIVERY_WILL_CALL)

    # Before confirming: Check Your Choices, confirm form with required entry-dates checkbox, LSD still needs you.
    get me_tickets_summary_url
    assert_response :success
    assert_select "h1", text: /Check Your Choices/
    assert_select "input[type='checkbox'][name='confirm_entry_dates'][required]"
    assert_select "input[type='submit'][value='Confirm My Choices']"
    assert_includes response.body, "LSD Items Still Need You"
    assert_includes response.body, "Banked for a Later Year"
    assert_includes response.body, "Not Claimed"
    assert_includes response.body, "Gift Ticket"
    assert_unique_dom_ids
    assert_neutral_wording

    # Verify every Change link targets a real step on /me/tickets or /me/tickets/lsd.
    valid_ranger_steps = TicketSteps::KEYS.map(&:to_s)
    valid_lsd_steps = LsdSteps::KEYS.map(&:to_s)
    css_select("main a").each do |link|
      href = link["href"].to_s
      next unless link.text.include?("Change")

      uri = URI.parse(href)
      step = Rack::Utils.parse_query(uri.query.to_s)["step"]
      if uri.path == me_tickets_path
        assert_includes valid_ranger_steps, step, "unexpected Ranger Change link #{href}" if step.present?
      elsif uri.path == me_tickets_lsd_path
        assert_includes valid_lsd_steps, step, "unexpected LSD Change link #{href}" if step.present?
      end
    end

    # Confirm both orders -> Your Ticketing Summary + Your Choices Are Saved + both bills + Box Office + SAPs.
    post me_tickets_finish_url, params: { confirm_entry_dates: "1" }
    post me_tickets_lsd_finish_url

    get me_tickets_summary_url
    assert_response :success
    assert_select "h1", text: /Your Ticketing Summary/
    assert_select "[role='heading']", text: /Tickets and Vehicle Passes/
    assert_includes response.body, "Your Choices Are Saved"
    assert_includes response.body, "Pay $725 for your LSD items"
    assert_includes response.body, "Pay $355 for your Ranger tickets"
    assert_includes response.body, "This is a separate bill."
    assert_includes response.body, "Pick up at the Box Office"
    assert_includes response.body, "Print your Setup Access Passes when they are emailed to"
    assert_includes response.body, "What Happens Next"
    assert_select "input[type='submit'][value='Confirm My Choices']", count: 0
    assert_unique_dom_ids
    assert_neutral_wording
    assert_equal AccessDocument::CLAIMED, lsd_t.reload.status
    assert_equal AccessDocument::CLAIMED, lsd_vp.reload.status
  end

  test "summary next steps cover free ticket, gift ticket, Staff Credential with errors, and nothing claimed" do
    set_lsd_settings

    # 1. Staff Credential (free ticket + Staff Credential pickup with missing date & locations) + Gift Ticket.
    access_document(:ar_staff_credential).update_columns(status: AccessDocument::CLAIMED, access_date: nil, access_any_time: false)
    access_document(:ar_spt).update_column(:status, AccessDocument::BANKED)
    access_document(:ar_vp_sp).update_column(:status, AccessDocument::QUALIFIED)
    access_document(:ar_gift).update_columns(status: AccessDocument::CLAIMED, delivery_method: AccessDocument::DELIVERY_POSTAL)
    access_document(:ar_sap).update_column(:status, AccessDocument::QUALIFIED)
    access_document(:ar_sapso).update_column(:status, AccessDocument::CANCELLED)
    Setting.find_or_create_by!(name: Setting::TAS_PICKUP_LOCATIONS).update!(value: "")
    Rails.cache.clear

    post me_tickets_finish_url
    get me_tickets_summary_url
    assert_response :success
    assert_includes response.body, "Open the email from Burning Man Ticketing and finish the checkout."
    assert_includes response.body, "Watch your email on or after July 21st for a message from tickets@burningman.org."
    assert_includes response.body, "We don't have your pickup date on file. Contact the Ranger Ticketing Team."
    assert_includes response.body, "Pickup locations aren't set yet. Contact the Ranger Ticketing Team."

    # With pickup date & pickup locations set -> shows Staff Credentialing line and locations.
    access_document(:ar_staff_credential).update_column(:access_date, Date.new(Current.year, 8, 16))
    Setting.find_or_create_by!(name: Setting::TAS_PICKUP_LOCATIONS).update!(value: "Gerlach Office")
    Rails.cache.clear
    get me_tickets_summary_url
    assert_includes response.body, "Pick up at Staff Credentialing on or after"
    assert_includes response.body, "Gerlach Office"

    # 2. Nothing claimed at all (all banked, no gift/SAP/VP) -> "Nothing. You claimed no items that need action."
    access_document(:ar_staff_credential).update_column(:status, AccessDocument::BANKED)
    access_document(:ar_vp_gift).update_column(:status, AccessDocument::QUALIFIED)
    access_document(:ar_gift).update_column(:status, AccessDocument::QUALIFIED)
    Provision.where(person: person(:active_ranger)).update_all(status: Provision::BANKED)
    get me_tickets_summary_url
    assert_response :success
    assert_includes response.body, "Nothing."
    assert_includes response.body, "You claimed no items that need action."
    assert_includes response.body, "No ticket or Vehicle Pass claimed. There is nothing to pay."
  end

  test "summary Provisions section shows status lines without prices, separates banked provisions, and states radios can't be banked" do
    set_lsd_settings
    access_document(:ar_staff_credential).update_column(:status, AccessDocument::CLAIMED)
    access_document(:ar_spt).update_column(:status, AccessDocument::BANKED)
    access_document(:ar_vp_gift).update_column(:status, AccessDocument::QUALIFIED)
    access_document(:ar_vp_sp).update_column(:status, AccessDocument::QUALIFIED)
    access_document(:ar_gift).update_column(:status, AccessDocument::QUALIFIED)

    # 1. Using earned provisions: status line, Change link, no price words anywhere in Provisions section.
    get me_tickets_summary_url
    assert_response :success
    provisions_section = css_select("section").find { |s| s.text.include?("Provisions don't go through Burning Man Ticketing.") }
    assert_not_nil provisions_section
    assert_includes provisions_section.text, "You will use these at this event."
    assert_select provisions_section, "a[href=?]", me_tickets_path(step: "provisions")
    assert_no_match(/\bFree\b|\$|\bPrice\b/, provisions_section.text)

    # Unclaimed Vehicle Pass note appears above the table when only a ticket is claimed.
    assert_includes response.body, "No Vehicle Pass claimed."

    # Use Provisions choice card on the step has no price.
    get me_tickets_url(step: "provisions")
    assert_select "#choice-provisions-claim .choice-price", count: 0

    # 2. Banked provisions: shown in Provisions section, NOT in Banked for a Later Year.
    Provision.where(person: person(:active_ranger)).update_all(status: Provision::BANKED)
    get me_tickets_summary_url
    provisions_section = css_select("section").find { |s| s.text.include?("Provisions don't go through Burning Man Ticketing.") }
    assert_includes provisions_section.text, "Banked for a later year."
    assert_includes provisions_section.text, "Use each one before it expires."
    assert_select provisions_section, "a[href=?]", me_tickets_path(step: "provisions")
    banked_section = css_select("section").find { |s| s.text.include?("Banked for a Later Year") }
    assert_not_nil banked_section
    assert_includes banked_section.text, "Special Price Ticket"
    assert_no_match(/Eat Pass|Wet Spot|Event Radio/, banked_section.text)

    # 3. Shift radio and specialized radio group both carry the can't-be-banked sentence on step and summary.
    group = AssetGroup.create!(type: Asset::TYPE_RADIO, title: "Command Operations")
    Provision.create!(person: person(:active_ranger), type: Provision::RADIO_SHIFT,
                      status: Provision::AVAILABLE, source_year: Current.year)
    Provision.create!(person: person(:active_ranger), type: Provision::RADIO_GROUP, asset_group: group,
                      status: Provision::AVAILABLE, source_year: Current.year)

    [me_tickets_url(step: "provisions"), me_tickets_summary_url].each do |url|
      get url
      assert_includes response.body, "Additional Shift Radio"
      assert_includes response.body, "Specialized Radio: Command Operations"
      assert_includes response.body, "These radios can't be banked."
      assert_includes response.body, "They are good for this event only. Check them out at Ranger HQ."
    end

    # 4. Empty LSD receipt says "You claimed nothing here. There is nothing to pay."
    create_lsd_items(person: person(:active_ranger))
    patch me_tickets_lsd_url, params: { choice: "none", step: "items" }
    get me_tickets_summary_url
    assert_includes response.body, "You claimed nothing here. There is nothing to pay."

    # 5. Allocated provisions: "Set for this event." and no Change link.
    person(:ranger_with_custom_gender).update_column(:bpguid, "cg-bpguid")
    sign_out
    sign_in_as(person(:ranger_with_custom_gender))
    get me_tickets_summary_url
    provisions_section = css_select("section").find { |s| s.text.include?("Provisions don't go through Burning Man Ticketing.") }
    assert_not_nil provisions_section
    assert_includes provisions_section.text, "Set for this event."
    assert_includes provisions_section.text, "Allocated provisions can't be banked."
    assert_select provisions_section, "a", count: 0
    assert_no_match(/\bFree\b|\$|\bPrice\b/, provisions_section.text)
  end

  test "summary Provisions section warns when banked provisions expire this year and stays quiet otherwise" do
    access_document(:ar_staff_credential).update_column(:status, AccessDocument::CLAIMED)
    access_document(:ar_spt).update_column(:status, AccessDocument::BANKED)
    this_year = Date.new(Current.year, 9, 15)
    next_year = Date.new(Current.year + 1, 9, 15)

    # Not banked (available) -> no lost-if-banked warning even though fixtures expire this year.
    get me_tickets_summary_url
    assert_no_match(/Left banked,/, response.body)

    # All banked and all three expire this year -> plural warning.
    Provision.where(person: person(:active_ranger)).update_all(status: Provision::BANKED, expires_on: this_year)
    get me_tickets_summary_url
    assert_select "p.text-warning.font-semibold i.fa-triangle-exclamation.icon-warning"
    assert_includes response.body, "Event Week Eat Pass, Wet Spot Access, and Event Radio expire this year. Left banked, they are lost."

    # Only Event Radio expires this year -> singular warning.
    provision(:ar_meals).update_column(:expires_on, next_year)
    provision(:ar_shower).update_column(:expires_on, next_year)
    get me_tickets_summary_url
    assert_includes response.body, "Event Radio expires this year. Left banked, it is lost."

    # All expire next year -> no warning.
    provision(:ar_radio).update_column(:expires_on, next_year)
    get me_tickets_summary_url
    assert_no_match(/Left banked,/, response.body)
  end

  test "declining pass, early, and gift saves the No choice on the card and rail, and claiming clears it" do
    access_document(:ar_spt).update_columns(status: AccessDocument::CLAIMED, delivery_method: AccessDocument::DELIVERY_WILL_CALL)
    access_document(:ar_staff_credential).update_column(:status, AccessDocument::BANKED)
    vp = access_document(:ar_vp_sp)
    vp.update_column(:status, AccessDocument::QUALIFIED)
    access_document(:ar_vp_gift).update_column(:status, AccessDocument::QUALIFIED)
    sap = access_document(:ar_sap)
    sap.update_column(:status, AccessDocument::QUALIFIED)
    gift = access_document(:ar_gift)
    gift.update_column(:status, AccessDocument::QUALIFIED)

    [
      { step: "pass", doc: vp, none_id: "choice-pass-none", notice: "No Vehicle Pass claimed.",
        claim: -> { patch me_tickets_document_status_url(vp.id), params: { status: "claimed", step: "pass" } } },
      { step: "early", doc: sap, none_id: "choice-sap-none", notice: "No Setup Access Pass claimed.",
        claim: -> { patch me_tickets_document_status_url(sap.id), params: { status: "claimed", step: "early" } } },
      { step: "gift", doc: gift, none_id: "choice-gift-#{gift.id}-none", notice: "No Gift Ticket claimed.",
        claim: -> { patch me_tickets_delivery_url, params: { delivery_method: "will_call", document_id: gift.id, step: "gift" } } }
    ].each do |entry|
      get me_tickets_url(step: entry[:step])
      assert_select "##{entry[:none_id]}[aria-pressed='false']"

      patch me_tickets_document_status_url(entry[:doc].id), params: { status: "qualified", step: entry[:step] }
      assert_redirected_to me_tickets_path(step: entry[:step])
      assert_equal entry[:notice], flash[:notice]

      follow_redirect!
      assert_select "##{entry[:none_id]}[aria-pressed='true']"
      assert_select "a[data-step='#{entry[:step]}']", text: /Not claimed/

      entry[:claim].call
      assert_redirected_to me_tickets_path(step: entry[:step])
      follow_redirect!
      assert_select "##{entry[:none_id]}[aria-pressed='false']"
    end
  end

  # --- Other periods -------------------------------------------------------

  test "the announce hub names the ticket earned and lists it with what is banked" do
    travel_to Time.zone.local(Current.year, 2, 15, 12)
    year = Current.year
    setting(:ticketing_period).update!(value: TicketingInfo::PERIOD_ANNOUNCE)
    access_document(:ar_spt).update_columns(source_year: year - 1, expiry_date: Date.new(year + 2, 9, 15))
    access_document(:ar_staff_credential).update_columns(status: AccessDocument::BANKED, source_year: year - 3,
                                                         expiry_date: Date.new(year, 9, 15))
    provision(:ar_meals).update_columns(status: Provision::BANKED, expires_on: Date.new(year + 1, 9, 15))
    # Available again, as Unbank Provisions leaves a banked radio, and one grant of two radios.
    provision(:ar_radio).update_columns(item_count: 2, expires_on: Date.new(year, 9, 15))
    provision(:ar_shower).update_column(:is_allocated, true)

    get me_tickets_url

    assert_response :success
    assert_includes response.body, "See what you earned at the last event and when you can claim it."
    assert_no_match(/Claim, bank, and set up/, response.body)
    assert_select "h2", text: "You Earned a Special Price Ticket"
    # The Setup Access Pass and the Vehicle Passes on file are not tickets.
    assert_equal ["Special Price Ticket Earned #{year - 1} · Expires September #{year + 2} New",
                  "Gift Ticket This event only",
                  "Staff Credential Earned #{year - 3} · Expires September #{year} Last Year to Use It",
                  "2 Event Radios Expires September #{year} Last Year to Use It",
                  "Event Week Eat Pass Expires September #{year + 1}"],
                 css_select("main ul.divide-y li").map { |item| item.text.squish }
    assert_select "[role='heading']", text: /What Happens Next/
    assert_includes response.body, "Free with a Staff Credential you claim, paid with a Special Price Ticket."
    assert_select "main form", count: 0
    assert_unique_dom_ids
    assert_neutral_wording
  end

  test "the announce hub gives the credits when no ticket was earned, and an older qualified ticket is not new" do
    travel_to Time.zone.local(Current.year, 2, 15, 12)
    setting(:ticketing_period).update!(value: TicketingInfo::PERIOD_ANNOUNCE)
    Setting.find_or_create_by(name: Setting::SP_TICKET_THRESHOLD).update!(value: "19")
    # Claimed in the last window and never exported: still the member's, and older.
    access_document(:ar_spt).update_columns(status: AccessDocument::CLAIMED, source_year: Current.year - 2)
    # Qualified, as Unbank Tickets leaves every banked ticket, but earned two events ago.
    access_document(:ar_staff_credential).update_column(:source_year, Current.year - 2)
    # Left from the event that is over.
    access_document(:ar_gift).update_column(:expiry_date, Date.new(Current.year - 1, 9, 15))

    get me_tickets_url

    assert_response :success
    assert_select "h2", text: "No Ticket Earned at the #{Current.year - 1} Event"
    assert_includes response.body, "A Special Price Ticket needs 19.00 credits and a Staff Credential needs zero credits."
    assert_includes response.body, "What you already have is still yours to claim in June or July."
    assert_select "main ul.divide-y li", text: /Staff Credential/
    assert_select "main ul.divide-y li", text: /Special Price Ticket/
    assert_select "main ul.divide-y li", text: /Gift Ticket/, count: 0
    assert_select "main ul.divide-y li", text: /New/, count: 0
  end

  test "the announce hub tells a member who holds only event items that they are theirs to claim" do
    travel_to Time.zone.local(Current.year, 2, 15, 12)
    setting(:ticketing_period).update!(value: TicketingInfo::PERIOD_ANNOUNCE)
    AccessDocument.where(person: person(:active_ranger)).update_all(status: AccessDocument::USED)
    Provision.where(person: person(:active_ranger)).update_all(status: Provision::USED)
    access_document(:ar_gift).update_column(:status, AccessDocument::QUALIFIED)
    access_document(:ar_vp_gift).update_columns(type: AccessDocument::VEHICLE_PASS_LSD, status: AccessDocument::QUALIFIED)

    get me_tickets_url

    assert_response :success
    assert_select "h2", text: "No Ticket Earned at the #{Current.year - 1} Event"
    assert_includes response.body, "What you already have is still yours to claim in June or July."
    assert_equal ["Gift Ticket This event only", "Vehicle Pass (LSD) This event only"],
                 css_select("main ul.divide-y li").map { |item| item.text.squish }
    assert_includes response.body, "Yours is listed above. Claim it in June or July."
    assert_no_match(/Not available through Rangers/, response.body)
  end

  test "the announce hub shows an empty state and no Vehicle Pass when nothing is held" do
    travel_to Time.zone.local(Current.year, 2, 15, 12)
    setting(:ticketing_period).update!(value: TicketingInfo::PERIOD_ANNOUNCE)
    AccessDocument.where(person: person(:active_ranger)).update_all(status: AccessDocument::USED)
    Provision.where(person: person(:active_ranger)).update_all(status: Provision::USED)

    get me_tickets_url

    assert_response :success
    assert_select "h2", text: "No Ticket Earned at the #{Current.year - 1} Event"
    assert_no_match(/still yours to claim/, response.body)
    assert_includes response.body, "Nothing earned at the last event and nothing banked."
    assert_select "main ul.divide-y", count: 0
    assert_includes response.body, "Not available through Rangers without a ticket."
  end

  test "an applicant's announce hub is the Setup Access Pass notice alone" do
    setting(:ticketing_period).update!(value: TicketingInfo::PERIOD_ANNOUNCE)
    sign_out
    sign_in_as(person(:prospective_ranger))

    get me_tickets_url

    assert_response :success
    assert_select "h2", text: "Setup Access Passes — Check Back in July"
    assert_no_match(/What You Have/, response.body)
  end

  test "the off-season hub says there is nothing to do and lists what is held, flagging its last year" do
    travel_to Time.zone.local(Current.year, 6, 15, 12)
    year = Current.year
    setting(:ticketing_period).update!(value: TicketingInfo::PERIOD_OFF_SEASON)
    access_document(:ar_spt).update_columns(source_year: year - 1, expiry_date: Date.new(year + 1, 9, 15))
    access_document(:ar_staff_credential).update_columns(status: AccessDocument::BANKED, source_year: year - 2,
                                                         expiry_date: Date.new(year, 9, 15))
    # A banked provision beside a usable one, one that lapsed last year, and one allocated for one event.
    provision(:ar_meals).update_columns(status: Provision::BANKED, expires_on: Date.new(year + 2, 9, 15))
    provision(:ar_radio).update_columns(status: Provision::BANKED, expires_on: Date.new(year - 1, 9, 15))
    provision(:ar_shower).update_column(:is_allocated, true)

    get me_tickets_url

    assert_response :success
    assert_includes response.body, "See what you have banked and when Ranger ticketing opens."
    assert_no_match(/Claim, bank, and set up/, response.body)
    assert_select "h2", text: "Nothing to Do Right Now"
    assert_includes response.body, "Ranger ticketing for the #{year} event has not opened."
    assert_equal ["Special Price Ticket Earned #{year - 1} · Expires September #{year + 1}",
                  "Staff Credential Earned #{year - 2} · Expires September #{year} Last Year to Use It",
                  "Event Week Eat Pass Expires September #{year + 2}"],
                 css_select("main ul.divide-y li").map { |item| item.text.squish }
    assert_select "[role='heading']", text: /What Happens Next/
    assert_select "main form", count: 0
    assert_unique_dom_ids
    assert_neutral_wording
  end

  test "the off-season hub shows an empty state when nothing is held" do
    setting(:ticketing_period).update!(value: TicketingInfo::PERIOD_OFF_SEASON)
    AccessDocument.where(person: person(:active_ranger)).update_all(status: AccessDocument::USED)
    Provision.where(person: person(:active_ranger)).update_all(status: Provision::USED)

    get me_tickets_url

    assert_response :success
    assert_includes response.body, "Nothing banked from previous volunteer efforts."
    assert_select "main ul.divide-y", count: 0
    assert_select "[role='heading']", text: /What Happens Next/
  end

  test "an applicant's off-season hub is the Setup Access Pass notice alone" do
    setting(:ticketing_period).update!(value: TicketingInfo::PERIOD_OFF_SEASON)
    sign_out
    sign_in_as(person(:prospective_ranger))

    get me_tickets_url

    assert_response :success
    assert_select "h2", text: "Setup Access Passes Are Closed for Now"
    assert_no_match(/What You Have Banked/, response.body)
  end

  test "closed period shows claimed items even when unconfirmed, without Change links or Change anything until" do
    set_lsd_settings
    # Member claimed SPT with no delivery method and never confirmed.
    access_document(:ar_spt).update_columns(status: AccessDocument::CLAIMED, delivery_method: AccessDocument::DELIVERY_NONE)
    access_document(:ar_staff_credential).update_column(:status, AccessDocument::BANKED)
    access_document(:ar_vp_sp).update_columns(status: AccessDocument::CLAIMED, delivery_method: AccessDocument::DELIVERY_NONE)
    setting(:ticketing_period).update!(value: TicketingInfo::PERIOD_CLOSED)
    Rails.cache.clear

    get me_tickets_url

    assert_response :success
    assert_includes response.body, "See what you claimed, what it costs, and what to do next."
    assert_no_match(/Claim, bank, and set up/, response.body)
    assert_includes response.body, "Ranger Ticketing Is Closed"
    assert_includes response.body, "Handled through <strong>ShowClix</strong>, not the Clubhouse. Watch for an email from tickets@burningman.org."
    assert_includes response.body, "Special Price Ticket"
    assert_select "span.text-error i.fa-triangle-exclamation.icon-error"
    assert_includes response.body, "Not chosen. Contact the Ranger Ticketing Team."
    assert_no_match(/Change anything until/, response.body)
    assert_select "main a", text: /\AChange/, count: 0
    assert_select "main form", count: 0
    assert_unique_dom_ids
    assert_neutral_wording
  end

  # --- Closed period: applicants -------------------------------------------

  def close_ticketing_as_applicant
    setting(:ticketing_period).update!(value: TicketingInfo::PERIOD_CLOSED)
    sign_out
    sign_in_as(person(:prospective_ranger))
    Position.create!(id: Position::TRAINING, title: "Training", type: Position::TYPE_TRAINING, active: true)
  end

  test "an applicant signed up for In-Person Training is told they get a SAP" do
    travel_to Time.zone.local(Current.year, 6, 15, 12)
    close_ticketing_as_applicant
    sign_up(person(:prospective_ranger), create_slot(Position.find(Position::TRAINING), begins: Current.time + 1.week))

    get me_tickets_url

    assert_response :success
    assert_select "p", text: /You get a Setup Access Pass/
    assert_select "p", text: /signed up for In-Person Training/
  end

  test "an applicant without In-Person Training is told they get no SAP" do
    close_ticketing_as_applicant

    get me_tickets_url

    assert_response :success
    assert_select "p", text: /You will not receive a Setup Access Pass/
    assert_select "p", text: /You get a Setup Access Pass/, count: 0
  end

  def assert_neutral_wording
    main = css_select("main").text
    assert_no_match(/\byour vehicle\b(?! pass)/i, main)
    assert_no_match(/\bdrive\b/i, main)
    assert_no_match(/\bride\b/i, main)
  end
end
