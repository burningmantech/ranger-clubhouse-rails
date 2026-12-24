# frozen_string_literal: true

# DaisyUI Modal Helper
# Uses native <dialog> element with DaisyUI modal classes
# Stimulus controller for programmatic show/hide
# See: https://daisyui.com/components/modal/
#
# Options for `modal`:
#   :id           - DOM id (auto-generated if omitted)
#   :placement    - "top", "bottom", "center" (default), or "end": a full-height
#                   slide-out from the right, its title pinned as the list scrolls
#   :closable     - whether backdrop/escape closes the dialog (default true)
#   :close_button - set false to suppress the auto-appended footer close button
#   :size         - :sm, :md (default), :lg, :xl, or :full — controls modal-box max-width
#   :class        - extra classes merged onto the <dialog> element
#   :on_demand    - true for a dialog that is part of the page: it stays closed
#                   until a button calls dialog#open, and can be opened again.
#                   Its wrapper carries data-controller="dialog"
#
module ModalHelper
  MODAL_HEADER = "modal-header-bar"
  MODAL_TITLE = "modal-title-text"
  MODAL_BODY = "modal-body-content"
  MODAL_FOOTER = "modal-footer-bar"

  SIZE_CLASSES = {
    sm: "max-w-sm",
    md: "max-w-md",
    lg: "max-w-2xl",
    xl: "max-w-4xl",
    full: "max-w-full"
  }.freeze

  # The slide-out's box and title bar. starting: gives the slide a place to
  # start from: most are opened as they are drawn. The box's top padding is
  # the bar's instead, so nothing shows above the bar once it is pinned.
  # scroll-pt-28 clears the bar with a title of three lines: without it a link
  # that takes the focus under the bar counts as in view and stays hidden.
  # The edges it shares with the screen are padded in components/safe-area.css.
  SLIDE_OUT_BOX = "w-11/12 h-dvh pt-0 scroll-pt-28 starting:translate-x-full"
  SLIDE_OUT_HEADER = "sticky top-0 z-10 bg-base-100 pt-4"

  def modal(options = {}, &block)
    modal_id = options.delete(:id) || "modal-#{SecureRandom.hex(4)}"
    close_button = options.delete(:close_button)
    placement = options.delete(:placement) || "center"
    closable = options.delete(:closable) != false
    on_demand = options.delete(:on_demand)
    size = options.delete(:size) || :lg
    size_class = SIZE_CLASSES[size] || SIZE_CLASSES[:md]

    modal_classes = ["modal size-auto max-h-none max-w-none overflow-y-auto", modal_placement_class(placement), options.delete(:class)].compact.join(" ").squish

    options[:id] = modal_id
    options[:class] = modal_classes
    if on_demand
      options["data-dialog-target"] = "dialog"
    else
      options["data-controller"] = "modal"
      options["data-modal-closable-value"] = closable.to_s
    end

    slide_out = placement == "end"
    modal_builder = ModalBuilder.new(self, modal_id,
                                     header_class: (SLIDE_OUT_HEADER if slide_out),
                                     close_action: on_demand ? "dialog#close" : "modal#hide")
    inner = content_tag(:div, class: class_names("modal-box", size_class, SLIDE_OUT_BOX => slide_out)) do
      content = capture(modal_builder, &block)
      unless modal_builder.footer_seen || close_button == false
        content += modal_builder.footer { modal_builder.close_button }
      end
      content
    end

    if closable
      inner += content_tag(:form, method: "dialog", class: "modal-backdrop") do
        content_tag(:button, "Close Dialog")
      end
    end

    # Every dialog opens with showModal(), so it is modal; the title, when the
    # block wrote one, is its name.
    options[:aria] = { modal: true, labelledby: modal_builder.title_id }.compact.merge(options[:aria] || {})

    content_tag :dialog, inner, options
  end

  # The scaffold every Turbo form dialog shares: the turbo-frame wrapper, a
  # modal without the auto-appended close footer (the form supplies its own),
  # and the title. The block renders the body. Partials that are streamed
  # into an existing "modal" frame pass frame: false. Other modal options
  # (size:, placement:, ...) pass through.
  def modal_dialog(title:, id: nil, frame: "modal", **options, &block)
    dialog = modal(id:, close_button: false, **options) do |m|
      m.title(title) + m.body(&block)
    end
    frame ? turbo_frame_tag(frame) { dialog } : dialog
  end

  # The standard dialog-form footer: a submit plus a Cancel that closes the
  # dialog. Pass the form builder to submit through it; without one a bare
  # submit_button is used. Extra options (variant:, ...) go to the submit.
  # Footers with more than one submit keep an explicit button_row.
  def modal_form_footer(form = nil, submit:, close: "Cancel", **submit_options)
    button_row do
      control = form ? form.submit(submit, **submit_options) : submit_button(submit, **submit_options)
      control + modal_close_button(close)
    end
  end

  def modal_close_dialog
    turbo_empty_frame "modal"
  end

  def modal_close_button(label = "Close")
    button_action label, :secondary, data: { action: "modal#hide" }
  end

  def confirm_modal(options = {})
    method = options[:method] || "get"

    {
      turbo_confirm: confirm_modal_dialog(options),
      turbo_method: method,
      turbo: "true"
    }
  end

  # Just the dialog markup for data-turbo-confirm — for callers that manage
  # their own submission, such as a submit button inside a form, where
  # turbo_method must not appear.
  #
  # The return value is a plain String on purpose, and marking it html_safe
  # would reopen a hole. This markup is not written into the page: it is
  # written into an attribute, read back out, and handed to innerHTML. The
  # browser decodes an attribute once when it reads it, so a value that is
  # already safe-marked arrives at innerHTML with its escaping stripped, and a
  # name someone chose for themselves -- a callsign, a title -- becomes live
  # markup. Left as a plain String, Rails escapes it going in, the browser's
  # decode takes that layer back off, and what reaches innerHTML is the dialog
  # with the borrowed text still escaped inside it.
  #
  # The same counting applies to what comes in. A plain message is escaped here
  # and arrives as text, which is what nearly every caller wants. A message
  # already marked safe is carried through as markup -- so anything borrowed
  # inside it has to have been escaped where it was put there, the way
  # StatusChangeWarnings fills its wording in with `%`. Marking a message safe
  # to get bold text, with a name or a title interpolated into it, is where
  # this stops holding.
  def confirm_modal_dialog(options = {})
    title = options[:title] || "Confirm"
    message = options[:message] || "Continue?"
    confirm_label = options[:confirm_label] || "Confirm"
    cancel_label = options[:cancel_label] || "Cancel"
    # Destructive confirmations pass variant: :error so the button that does the
    # damage does not look like the safe default.
    confirm_variant = options[:variant] || :primary

    dialog = modal do |m|
      safe_join([
                  m.title(title),
                  m.body { message },
                  m.footer do
                    safe_join([
                                button_action(confirm_label, confirm_variant, id: "turbo-confirm-button"),
                                button_action(cancel_label, :secondary, id: "turbo-cancel-button")
                              ])
                  end
                ])
    end

    String.new(dialog)
  end

  def modal_placement_class(placement)
    case placement
    when "top"
      "modal-top"
    when "bottom"
      "modal-bottom"
    when "end"
      "modal-end"
    else
      "modal-middle"
    end
  end

  # Builder DSL for constructing modal content sections (title, body, footer).
  class ModalBuilder
    include ButtonHelper
    include IconHelper

    # title_id: the heading's id once title has run, for the dialog's aria-labelledby.
    attr_reader :template, :modal_id, :footer_seen, :title_id

    def initialize(template, modal_id, header_class: nil, close_action: "modal#hide")
      @template = template
      @modal_id = modal_id
      @header_class = header_class
      @close_action = close_action
      @footer_seen = false
      @title_id = nil
    end

    def title(header = nil, options = {}, &block)
      @title_id = options[:id] ||= "#{modal_id}-title"
      @template.content_tag :div, class: @template.class_names(MODAL_HEADER, @header_class) do
        options[:class] = "#{MODAL_TITLE} #{options[:class]}".squish
        icon_html = fa_icon(:xmark, :solid, class: "w-3 h-4", "aria-hidden": "true") +
                    @template.content_tag(:span, "Close modal", class: "sr-only")
        heading = @template.content_tag(:h3, options) do
          block_given? ? @template.capture(&block) : header
        end
        close_btn = @template.button_action(icon_html, :ghost,
                                            class: "btn-square", data: { action: @close_action })
        heading + close_btn
      end
    end

    def body(options = {}, &block)
      options[:class] = "#{MODAL_BODY} #{options[:class]}".squish
      @template.content_tag :div, options do
        @template.capture(&block) if block_given?
      end
    end

    def footer(options = {}, &block)
      @footer_seen = true
      options[:class] = "#{MODAL_FOOTER} #{options[:class]}".squish
      @template.button_row options do
        @template.capture(&block)
      end
    end

    def close_button(label = "Close")
      @template.button_action(label, :secondary, data: { action: @close_action })
    end
  end
end
