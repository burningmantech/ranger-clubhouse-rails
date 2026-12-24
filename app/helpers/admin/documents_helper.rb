# frozen_string_literal: true

module Admin::DocumentsHelper
  # What a document belongs to: the title of its team or position, or its tag. A
  # deleted team or position leaves its document behind, and that is said.
  #
  # titles: titles by id, by document type
  def document_owner(document, titles)
    return tag.span(document.association_key, class: "font-mono") unless document.record_type?

    titles[document.association_type][document.association_key.to_i] ||
      ui_badge("#{document.association_type.capitalize} deleted", :error)
  end

  # The heading over one type's documents. "Content" has no plural.
  def document_section_title(type)
    label = Document::TYPE_LABELS.fetch(type)
    type == Document::TYPE_CONTENT ? label : label.pluralize
  end
end
