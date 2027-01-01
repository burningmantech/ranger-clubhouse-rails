# frozen_string_literal: true

require "test_helper"

class AppFormBuilderTest < ActionView::TestCase
  include FormHelper

  class MockPerson
    include ActiveModel::Model
    attr_accessor :name, :email, :age, :bio, :terms, :status, :country

    validates :name, presence: true
    validates :email, format: { with: URI::MailTo::EMAIL_REGEXP }
  end

  setup do
    @person = MockPerson.new(name: "John Doe", email: "john@example.com")
  end

  test "text_field generates proper markup" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.text_field :name, label: "Full Name" %>
      <% end %>
    ERB

    assert_select "label.block.mb-1.font-medium.text-heading", text: "Full Name"
    assert_select "input[type=text].input"
  end

  test "text_field with required option shows indicator" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.text_field :name, label: "Full Name", required: true %>
      <% end %>
    ERB

    # The indicator has to live inside the <label> so it is announced as part of
    # the field name. What markup carries it is styling, and is not pinned.
    assert_select "label", text: /Full Name.*required/i
    assert_select "input[required]"
  end

  test "email_field generates proper markup" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.email_field :email, label: "Email Address" %>
      <% end %>
    ERB

    assert_select "label", text: "Email Address"
    assert_select "input[type=email]"
  end

  test "text_area generates proper markup" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.text_area :bio, label: "Biography" %>
      <% end %>
    ERB

    assert_select "label", text: "Biography"
    assert_select "textarea.textarea"
  end

  # ------------------------------------------------------------ maxlength

  # ApplicationRecord.length_limit: a model's own length rule, else a varchar
  # column's width. A text column's limit is bytes, so its field gets none, and
  # a password's column holds a hash, so its width says nothing about the text.
  test "a model attribute's field takes the most its record can store as its maxlength" do
    render inline: <<~ERB, locals: { vehicle: Vehicle.new, person: Person.new }
      <%= ui_form(vehicle, "/vehicles") do |f| %>
        <%= f.text_field :vehicle_make, label: "Make", show_counter: true %>
        <%= f.text_area :notes, label: "Notes" %>
      <% end %>
      <%= ui_form(person, "/people") do |f| %>
        <%= f.text_field :callsign_pronounce, label: "Pronunciation" %>
        <%= f.text_area :emergency_contact, label: "Emergency Contact" %>
        <%= f.password_field :password, label: "Password" %>
        <%= f.telephone_field :home_phone, label: "Phone" %>
      <% end %>
    ERB

    assert_select "input[name='vehicle[vehicle_make]'][maxlength='191'][data-controller~='input-counter']"
    # Rails would copy the limit into size, which widens an auto-width input.
    assert_select "input[name='vehicle[vehicle_make]'][size]", count: 0
    assert_select "textarea[name='vehicle[notes]']:not([maxlength])"
    # The model's 20 rather than the column's 200; a text column's own rule counts too.
    assert_select "input[name='person[callsign_pronounce]'][maxlength='20']"
    assert_select "textarea[name='person[emergency_contact]'][maxlength='2000']"
    assert_select "input[name='person[password]']:not([maxlength])"
    # A phone is stored as the app reformats it, so its rule of 25 says nothing
    # about what may be typed.
    assert_select "input[name='person[home_phone]']:not([maxlength])"
  end

  test "a view's own maxlength wins over the record's, and nil leaves it off" do
    render inline: <<~ERB, locals: { vehicle: Vehicle.new }
      <%= ui_form(vehicle, "/vehicles") do |f| %>
        <%= f.text_field :vehicle_year, label: "Year", maxlength: 4 %>
        <%= f.text_field :vehicle_model, label: "Model", maxlength: nil %>
      <% end %>
    ERB

    assert_select "input[name='vehicle[vehicle_year]'][maxlength='4']"
    assert_select "input[name='vehicle[vehicle_model]']:not([maxlength])"
  end

  test "a form object's field has no maxlength unless the view gives one" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.text_field :name, label: "Full Name" %>
      <% end %>
    ERB

    assert_select "input[type=text]:not([maxlength])"
  end

  # ------------------------------------------------------------ rich_text_area

  test "rich_text_area renders the editor as the field itself, holding what was saved" do
    @person.bio = "<p>Written <strong>earlier</strong></p>"

    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.rich_text_area :bio, label: "Biography", required: true, help_text: "Say a little." %>
      <% end %>
    ERB

    editor = css_select("lexxy-editor").first
    assert editor, "no <lexxy-editor> was rendered"

    # It submits under its own name: nothing else carries the value.
    assert_match(/\[bio\]\z/, editor["name"])
    assert_equal "<p>Written <strong>earlier</strong></p>", editor["value"]
    assert_select "input[type=hidden][name$='[bio]']", count: 0

    # One id serves the label, and the help text is what describes it.
    assert_select "label[for=?]", editor["id"], text: /Biography/
    assert_equal "#{editor["id"]}_hint", editor["aria-describedby"]
    assert_select "##{editor["id"]}_hint", text: "Say a little."

    # Lexxy sets aria-required from `required` itself, so only the attribute is written.
    assert editor.key?("required")
    assert_nil editor["aria-required"]

    # No uploads, the lazy loader, a page update that leaves the editor alone,
    # and the rules that style what is being typed.
    assert_equal "false", editor["attachments"]
    assert_includes editor["data-controller"].split, "lexxy"
    assert editor.key?("data-morph-skip")
    assert_includes editor["class"].split, "lexxy-content"
  end

  # The tag helper escapes only the quotes of a SafeBuffer. Text that was saved
  # as &lt;b&gt; and then marked safe would reach the editor as a real <b> tag,
  # so the value goes in as a plain String, whatever it was marked as.
  test "rich_text_area hands the editor text as text, whatever it was marked as" do
    @person.bio = ActiveSupport::SafeBuffer.new("&lt;b&gt; is how bold is written")

    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.rich_text_area :bio, label: "Biography" %>
      <% end %>
    ERB

    assert_equal "&lt;b&gt; is how bold is written", css_select("lexxy-editor").first["value"]
  end

  # The editor keeps no image, so saving text that has one removes it. The form
  # says so before the save. The image is also taken out of what the editor is
  # handed: left in, it is dropped there with the spaces on either side of it.
  test "rich_text_area warns that images will be removed, and keeps the words around one apart" do
    @person.bio = %(<p>Press <img src="/icon.png"> to continue.</p><p><a href="https://example.com"><img src="/a.png"></a></p>)

    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.rich_text_area :bio, label: "Biography" %>
      <% end %>
    ERB

    assert_select "[role=alert]", text: /This text has 2 images, which the editor cannot keep\. Saving removes them\./
    value = Nokogiri::HTML5.fragment(css_select("lexxy-editor").first["value"])
    assert_equal "Press to continue.", value.at_css("p").text.squish
    assert_empty value.css("img, a"), "the image, and the link that held nothing else, are both gone"
  end

  test "rich_text_area says nothing about images when the text has none, and one image reads as one" do
    @person.bio = "<p>Words only</p>"
    @person.status = %(<p><img src="/a.png"> One</p>)

    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.rich_text_area :bio, label: "Biography" %>
        <%= f.rich_text_area :status, label: "Status" %>
      <% end %>
    ERB

    assert_select "[role=alert]", count: 1, text: /This text has an image, which the editor cannot keep\. Saving removes it\./
  end

  # A form that comes back from a rejected save holds what the editor sent, which
  # has no image left in it. The saved text still has every one, and the saved
  # text is what the warning is about.
  test "rich_text_area still warns about an image on file when the form comes back from a rejected save" do
    announcement = motd(:ranger_announcement)
    announcement.update_column(:message, %(<p>Gate map <img src="/map.png"></p>))
    announcement.message = "<p>Gate map</p>"

    render inline: <<~ERB, locals: { announcement: }
      <%= ui_form(announcement, "/announcements") do |f| %>
        <%= f.rich_text_area :message, label: "Message" %>
      <% end %>
    ERB

    assert_select "[role=alert]", text: /This text has an image, which the editor cannot keep\./
    assert_equal "<p>Gate map</p>", css_select("lexxy-editor").first["value"]
  end

  # The editor puts "https://" in front of a link it takes for a bare host name,
  # which is wrong for a link written relative to a folder. "./" says the same
  # thing in a form the editor leaves alone. Everything else is its business.
  test "rich_text_area keeps a link that is relative to a folder pointing where it did" do
    hrefs = %w[docs/map.pdf me/schedule /me/x ../up www.example.org/page map.pdf mailto:a@b.c https://x.y/z #top ?year=2024]
    @person.bio = safe_join(hrefs.map { |href| tag.a("link", href:) })

    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.rich_text_area :bio, label: "Biography" %>
      <% end %>
    ERB

    handed = Nokogiri::HTML5.fragment(css_select("lexxy-editor").first["value"]).css("a").map { |link| link["href"] }
    assert_equal %w[./docs/map.pdf ./me/schedule] + hrefs.drop(2), handed
  end

  test "rich_text_area marks a field with errors by its border, and keeps any controller already set" do
    @person.valid?
    @person.errors.add(:bio, "can't be blank")

    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.rich_text_area :bio, label: "Biography", width: "w-full", data: { controller: "autosave" } %>
      <% end %>
    ERB

    editor = css_select("lexxy-editor").first
    assert_equal %w[autosave lexxy], editor["data-controller"].split
    # A plain utility, which beats the vendored chrome because that sits in a layer.
    assert_equal %w[lexxy-content w-full border-error border-2], editor["class"].split
    assert_select "div[role=alert]", text: /can't be blank/
    assert_select "label.text-error"
  end

  test "select generates proper markup" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.select :country, [["USA", "us"], ["Canada", "ca"]], { label: "Country" } %>
      <% end %>
    ERB

    assert_select "label", text: "Country"
    assert_select "select.select"
  end

  test "collection_select supports builder options in html_options slot" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.collection_select :country,
            [["USA", "us"], ["Canada", "ca"]],
            :last, :first,
            { include_blank: "Select a country" },
            { label: "Country", required: true, help_text: "Pick one", class: "font-mono" } %>
      <% end %>
    ERB

    assert_select "label", text: /Country.*required/i
    assert_select "select.select.font-mono[required][aria-describedby]"
    assert_select "div.mt-1.text-sm.text-body", text: "Pick one"
  end

  test "check_box generates proper markup" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.check_box :terms, label: "I agree" %>
      <% end %>
    ERB

    assert_select "input[type=checkbox].checkbox"
    assert_select "label span", text: "I agree"
  end

  test "check_box honours required: as every other field does" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.check_box :terms, label: "I agree", required: true %>
      <% end %>
    ERB

    assert_select "input[type=checkbox][required]"
    assert_select "label", text: /I agree.*\(required\)/
  end

  # Beside the box, the label column's text is a real label for it, so the box
  # is named without an inline_label, and the mark goes there once.
  test "check_box in the horizontal layout names the box from the label column" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people", layout: :horizontal) do |f| %>
        <%= f.check_box :terms, label: "Terms", required: true %>
      <% end %>
    ERB

    assert_select "label[for$=_terms]", text: /Terms.*\(required\)/
    assert_select "span.text-sm.text-error", text: "(required)", count: 1
  end

  # Every label `for` and every aria-describedby points at an element on the page.
  def assert_labels_and_hints_resolve
    labels = css_select("label[for]")
    assert_predicate labels, :any?
    labels.each { |label| assert_select "##{label["for"]}", 1, "label for=#{label["for"]} names nothing" }
    css_select("[aria-describedby]").each do |field|
      assert_select "##{field["aria-describedby"]}", 1, "aria-describedby=#{field["aria-describedby"]} points at nothing"
    end
  end

  test "check_box's label names the box by the id the view passed" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people", layout: :horizontal) do |f| %>
        <%= f.check_box :terms, label: "Terms", id: "own-terms" %>
      <% end %>
    ERB

    assert_select "input[type=checkbox]#own-terms"
    assert_select "label[for=own-terms]", count: 2
    assert_labels_and_hints_resolve
  end

  test "check_box with multiple: names the box by the id Rails gives it, the value included" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people", layout: :horizontal) do |f| %>
        <%= f.check_box :status, { label: "Active", multiple: true, help_text: "Pick any" }, "active", nil %>
      <% end %>
    ERB

    box = css_select("input[type=checkbox]").first
    assert_equal "app_form_builder_test_mock_person_status_active", box["id"]
    assert_select "label[for=?]", box["id"], count: 2
    assert_equal "#{box["id"]}_hint", box["aria-describedby"]
    assert_labels_and_hints_resolve
  end

  test "a scopeless form's multiple: check_box keeps the bare array name and its own id" do
    render inline: <<~ERB
      <%= form_with url: "/graduate", builder: AppFormBuilder do |f| %>
        <%= f.check_box :person_ids, { label: "Force graduate Tinsel", multiple: true, checked: false,
                                       id: "graduate-7", wrapper: false }, 7, nil %>
      <% end %>
    ERB

    assert_select "label[for=graduate-7] > input#graduate-7[name=?][value=7]:not([checked])", "person_ids[]"
    assert_select "input[type=hidden][name=?]", "person_ids[]", count: 0
  end

  test "fields under a nested, indexed scope are labelled by the ids Rails gives them" do
    render inline: <<~ERB
      <%= fields "settings[alerts][3]", builder: AppFormBuilder do |af| %>
        <%= af.check_box :terms, label: "Terms", help_text: "Read them" %>
        <%= af.text_field :name, label: "Name", help_text: "Yours", layout: :horizontal %>
      <% end %>
    ERB

    assert_select "input[type=checkbox][aria-describedby]"
    assert_select "input[type=text][aria-describedby]"
    assert_labels_and_hints_resolve
  end

  test "check_box ties its help text to the box" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.check_box :terms, label: "I agree", help_text: "Weekly updates" %>
      <% end %>
    ERB

    box = css_select("input[type=checkbox]").first
    assert_select "##{box["aria-describedby"]}", text: "Weekly updates"
    assert_select "input[type=hidden][aria-describedby]", count: 0
  end

  test "a text field's label and hint follow the id the view passed" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.text_field :name, label: "Name", id: "own-name", help_text: "Yours" %>
      <% end %>
    ERB

    assert_select "label[for=own-name]"
    assert_select "input#own-name[aria-describedby=own-name_hint]"
    assert_labels_and_hints_resolve
  end

  test "the required mark is the visible word at text-sm" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.text_field :name, label: "Full Name", required: true %>
      <% end %>
    ERB

    assert_select "label span.text-sm.text-error", text: "(required)"
    assert_select "label .text-xs", count: 0
  end

  test "radio_button generates proper markup" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.radio_button :status, "active", label: "Active" %>
      <% end %>
    ERB

    assert_select "input[type=radio].radio"
    assert_select "label", text: "Active"
    # The 36px label is the hit area, so the radio sits inside it.
    assert_select "label.min-h-9 > input[type=radio]"
  end

  test "field with help_text shows help text" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.text_field :name, label: "Name", help_text: "Enter your full name" %>
      <% end %>
    ERB

    assert_select "div.mt-1.text-sm.text-body", text: "Enter your full name"
    assert_select "input[aria-describedby]"
  end

  test "field with errors shows error message" do
    @person.valid?
    @person.errors.add(:name, "can't be blank")

    @person.errors.add(:terms, "must be accepted")

    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.text_field :name, label: "Name" %>
        <%= f.check_box :terms, label: "I agree" %>
        <%= f.text_field :email, label: "Email" %>
      <% end %>
    ERB

    assert_select "input.input-error[aria-invalid=true]"
    assert_select "input[type=checkbox].checkbox-error[aria-invalid=true]"
    assert_select "input[aria-invalid]", count: 2, message: "a field with no error is not marked invalid"
    assert_select "div[role=alert]", text: /can't be blank/
    assert_select "label.text-error"
  end

  # A fieldset has no field of its own to hang these on, so a view draws them
  # through the builder rather than copying their markup.
  test "a view can draw a group's own help and error lines through the builder" do
    @person.errors.add(:country, "Choose a country.")
    @person.errors.add(:country, "That country is not offered.")

    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people", no_error_summary: true) do |f| %>
        <%= f.help_text_tag("Pick one.", "country-help") %>
        <%= f.error_message(:country, "country-error") %>
        <%= f.error_message(:name, "name-error") %>
      <% end %>
    ERB

    assert_select "div#country-help.text-sm", text: "Pick one."
    assert_select "div#country-error[role=alert] span", text: "Choose a country. That country is not offered."
    assert_select "#name-error", count: 0, message: "a field with no error draws nothing"
  end

  # A comma between two sentences reads "Choose a country., That country...".
  test "a field's error line joins whole sentences with a space and fragments with a comma" do
    @person.errors.add(:country, "Choose a country.")
    @person.errors.add(:country, "That country is not offered.")
    @person.errors.add(:name, "is too short")
    @person.errors.add(:name, "is invalid")

    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people", no_error_summary: true) do |f| %>
        <%= f.text_field :country, label: "Country" %>
        <%= f.text_field :name, label: "Name" %>
      <% end %>
    ERB

    assert_select "div[role=alert] span", text: "Choose a country. That country is not offered."
    assert_select "div[role=alert] span", text: "is too short, is invalid"
  end

  test "form displays error summary when model has errors" do
    @person.name = ""
    @person.email = "invalid"
    @person.valid?

    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.text_field :name %>
      <% end %>
    ERB

    assert_select "div.box.box-error", count: 1
    assert_select "div.font-semibold", text: /Please fix the following/
    assert_select "#form-error-summary ul.list-bulleted > li", count: 2
  end

  test "form without error summary skips error display" do
    @person.name = ""
    @person.valid?

    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people", no_error_summary: true) do |f| %>
        <%= f.text_field :name %>
      <% end %>
    ERB

    assert_select "div.box.box-error", count: 0
  end

  test "submit button has proper styling" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.submit "Save" %>
      <% end %>
    ERB

    assert_select "input[type=submit].btn"
    assert_select "input[type=submit].btn-primary"
  end

  test "field without wrapper skips wrapper div" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.text_field :name, wrapper: false %>
      <% end %>
    ERB

    assert_select "div.mb-3 > input[type=text]", count: 0
    assert_select "input[type=text]", count: 1
  end

  test "custom wrapper class is applied" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.text_field :name, wrapper_class: "mb-10 custom-class" %>
      <% end %>
    ERB

    assert_select "div.mb-10.custom-class"
  end

  test "custom field class is merged with default classes" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.text_field :name, class: "font-mono" %>
      <% end %>
    ERB

    assert_select "input.input.font-mono"
  end

  test "fieldset groups fields with legend" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.fieldset "Personal Info" do %>
          <%= f.text_field :name, label: "Name" %>
        <% end %>
      <% end %>
    ERB

    assert_select "fieldset"
    assert_select "legend", text: "Personal Info"
    assert_select "fieldset div.space-y-3"
  end

  test "horizontal layout renders with responsive classes" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people", layout: :horizontal) do |f| %>
        <%= f.text_field :name, label: "Name" %>
      <% end %>
    ERB

    assert_select "div.flex.flex-col.lg\\:flex-row"
    # Horizontal means the label sits beside the input instead of stacked above
    # it (the vertical default is "block mb-1"). Alignment inside that column is
    # styling, not behaviour, so it is not asserted.
    assert_select "label", text: "Name"
    assert_select "label.block.mb-1", count: 0
  end

  test "form_row creates responsive row" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= form_row do %>
          <%= f.text_field :name, label: "Name" %>
          <%= f.email_field :email, label: "Email" %>
        <% end %>
      <% end %>
    ERB

    assert_select "div.flex.flex-col.lg\\:flex-row.gap-3"
  end

  test "DaisyUI input class is applied" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.text_field :name, label: "Name" %>
      <% end %>
    ERB

    assert_select "input.input"
  end

  test "compact wrapper spacing is applied" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.text_field :name, label: "Name" %>
      <% end %>
    ERB

    assert_select "div.mb-3"
  end

  test "uses tag builder for fieldset" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.fieldset "Contact" do %>
          <%= f.email_field :email, label: "Email" %>
        <% end %>
      <% end %>
    ERB

    assert_select "fieldset.form-fieldset"
    assert_select "fieldset > legend"
    assert_select "fieldset > div.space-y-3"
  end

  test "a fieldset legend with an icon escapes its text" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.fieldset "<b>Contact</b>", icon: "car", icon_type: :solid do %>
          <%= f.email_field :email, label: "Email" %>
        <% end %>
      <% end %>
    ERB

    assert_select "fieldset > legend > i.fa-car"
    assert_select "fieldset > legend b", false
    assert_select "fieldset > legend", text: "<b>Contact</b>"
  end

  test "collection_radio_buttons default behavior is inline" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.collection_radio_buttons :status,
            [["Active", "active"], ["Inactive", "inactive"]],
            :last, :first,
            { label: "Status", layout: :horizontal } %>
      <% end %>
    ERB

    # The name sits beside the radios, and is still the group's legend
    assert_select "fieldset[role=radiogroup] > legend.float-start.font-medium.text-heading", text: "Status"
    # Wrapper should use horizontal layout with lg:flex-row
    assert_select "fieldset.lg\\:flex-row"
    # Each radio sits inside its 36px label
    assert_select "label.min-h-9 > input[type=radio]", count: 2
  end

  test "collection_radio_buttons inline on auto layout names the group with a legend" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.collection_radio_buttons :status,
            [["Active", "active"], ["Inactive", "inactive"]],
            :last, :first,
            { label: "Status", layout: :auto, required: true } %>
      <% end %>
    ERB

    assert_select "fieldset[role=radiogroup] > legend.lg\\:float-start", text: /Status.*\(required\)/
  end

  test "collection_radio_buttons with label_position stacked on horizontal layout" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.collection_radio_buttons :status,
            [["Active", "active"], ["Inactive", "inactive"]],
            :last, :first,
            { label: "Status", layout: :horizontal, label_position: :stacked } %>
      <% end %>
    ERB

    # Label should be a legend inside a radiogroup fieldset (accessible group name)
    assert_select "fieldset[role=radiogroup] legend.block.mb-1.font-medium.text-heading", text: "Status"
    # Wrapper should NOT use lg:flex-row (would force side-by-side)
    assert_select "div.lg\\:flex-row", count: 0
    # Wrapper should be the vertical fieldset wrapper
    assert_select "fieldset.mb-3"
    # Radio buttons should still use horizontal multi-column orientation classes
    assert_select "div.columns-1.lg\\:columns-3"
  end

  test "collection_radio_buttons with label_position stacked on auto layout" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.collection_radio_buttons :status,
            [["Active", "active"], ["Inactive", "inactive"]],
            :last, :first,
            { label: "Status", layout: :auto, label_position: :stacked } %>
      <% end %>
    ERB

    # Label should be a legend inside a radiogroup fieldset (accessible group name)
    assert_select "fieldset[role=radiogroup] legend.block.mb-1.font-medium", text: "Status"
    # Wrapper should NOT use lg:flex-row (would force side-by-side)
    assert_select "div.lg\\:flex-row", count: 0
    # Wrapper should be the vertical fieldset wrapper
    assert_select "fieldset.mb-3"
    # Radio buttons should still use auto multi-column orientation classes
    assert_select "div.space-y-1.lg\\:columns-2"
  end

  test "collection_radio_buttons with invalid label_position falls back to inline" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.collection_radio_buttons :status,
            [["Active", "active"], ["Inactive", "inactive"]],
            :last, :first,
            { label: "Status", layout: :horizontal, label_position: :invalid } %>
      <% end %>
    ERB

    # Should fall back to inline (legend with horizontal label classes)
    assert_select "legend.float-start.font-medium.text-heading", text: "Status"
    # Wrapper should use horizontal layout with lg:flex-row
    assert_select "fieldset.lg\\:flex-row"
  end

  test "collection_radio_buttons stacked preserves radio orientation classes" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.collection_radio_buttons :status,
            [["Active", "active"], ["Inactive", "inactive"], ["Pending", "pending"]],
            :last, :first,
            { label: "Status", layout: :horizontal, label_position: :stacked } %>
      <% end %>
    ERB

    # Verify horizontal orientation is preserved inside stacked fieldset wrapper
    assert_select "div.columns-1.lg\\:columns-3" do
      assert_select "input[type=radio]", count: 3
    end
  end

  test "collection_radio_buttons stacked displays field suffix correctly" do
    @person.valid?
    @person.errors.add(:status, "must be selected")

    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.collection_radio_buttons :status,
            [["Active", "active"], ["Inactive", "inactive"]],
            :last, :first,
            { label: "Status", layout: :horizontal, label_position: :stacked } %>
      <% end %>
    ERB

    # Error message should still appear
    assert_select "div[role=alert]", text: /must be selected/
  end

  test "collection_radio_buttons vertical layout ignores label_position" do
    render inline: <<~ERB, locals: { person: @person }
      <%= ui_form(person, "/people") do |f| %>
        <%= f.collection_radio_buttons :status,
            [["Active", "active"], ["Inactive", "inactive"]],
            :last, :first,
            { label: "Status", label_position: :stacked } %>
      <% end %>
    ERB

    # Vertical layout uses fieldset/legend, so label_position doesn't apply
    assert_select "fieldset"
    assert_select "legend", text: "Status"
  end
end
