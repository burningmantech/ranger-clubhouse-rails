# frozen_string_literal: true

# Renders one mail template against the values a mailer supplied.
#
# Liquid reads plain values only, and prints them exactly as it finds them, so
# two things happen on the way in. Keys become strings, because that is what
# Liquid looks a value up by. And for an HTML part every string is escaped, so
# something a person typed cannot bring markup with it; text already prepared as
# HTML is left alone, so nothing is escaped twice. A plain text part is never
# escaped, because there the escapes would show.
#
# A template is typed by a VC, so a runaway loop must not hold a request or a
# mail job: rendering stops with Liquid::MemoryError past a megabyte of output
# or a million render steps, far beyond any real email (SEC-INJECT-10). The
# same megabyte bounds what `assign` and `capture` may build up along the way,
# which never reaches the output and so escapes the length limit.
module MailTemplateRenderer
  RENDER_LENGTH_LIMIT = 1_000_000
  RENDER_SCORE_LIMIT = 1_000_000
  ASSIGN_SCORE_LIMIT = 1_000_000

  module_function

  def render(source, values, escape_html: true)
    template = Liquid::Template.parse(source)
    template.resource_limits.render_length_limit = RENDER_LENGTH_LIMIT
    template.resource_limits.render_score_limit = RENDER_SCORE_LIMIT
    template.resource_limits.assign_score_limit = ASSIGN_SCORE_LIMIT
    template.render!(prepare(values, escape_html))
  end

  def prepare(value, escape_html)
    case value
    when Hash
      value.to_h { |key, item| [key.to_s, prepare(item, escape_html)] }
    when Array
      value.map { |item| prepare(item, escape_html) }
    when String
      escape_html ? ERB::Util.html_escape(value) : value
    else
      value
    end
  end
end
