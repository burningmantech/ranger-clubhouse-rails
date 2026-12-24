# frozen_string_literal: true

# Resource-document CRUD — the fetch-or-scaffold editor and the actions behind
# it — shared by every page that manages the single document an entity
# publishes: the training interface's Trainer Resources page and Teams &
# Positions › Team Documents. (Laravel: DocumentController's resourceEdit,
# store, update, and resourceDelete.)
#
# A document names the entity it belongs to (Document.association_for), so an
# entity has one or none, and renaming the entity never loses it.
#
# The actions are identical everywhere; only the owning entity, who may edit,
# and the surrounding URLs differ, so each including controller supplies six
# hooks:
#
#   resource_entity          the team or position that owns the document. It must
#                            be available whenever this concern's gate runs,
#                            which is when the concern is included in the
#                            callback chain: set it in a callback that runs
#                            earlier (a parent class's, or one declared above
#                            the include), or memoize a lookup
#   can_manage_resource?     may this viewer create, edit, or delete it — also
#                            what the read page hangs its Edit affordance on
#   resource_show_path       the read page; Save, Cancel, and Delete land here
#   resource_return_label    how the editor's back link names that page
#   resource_form_path       where the form posts — create, update, and delete
#                            all address it
#   resource_document_label  how flashes and errors name the document
#
# The templates live in app/views/common/resource_documents/: each controller
# keeps a one-line edit stub that renders the shared editor (and says who reads
# the document), and each read page renders the shared _document partial under
# its own hero.
#
# The description is set by the first save; later saves touch the body alone.
module ResourceDocumentCrudConcern
  extend ActiveSupport::Concern

  included do
    before_action :authorize_resource_management, only: %i[edit create update destroy]

    helper_method :resource_entity, :can_manage_resource?, :resource_show_path, :resource_return_label,
                  :resource_form_path, :resource_document_label
  end

  def edit
    @document = find_resource_document || scaffold_resource_document
  end

  def create
    # A second save from a form opened before the first one landed -- another
    # manager's, or this one's after Back -- edits the document that now exists
    # rather than being refused as the entity's second.
    return update if find_resource_document

    @document = scaffold_resource_document
    return editor_not_loaded unless resource_document_params.key?(:body)

    @document.body = submitted_body
    @document.person_create_id = Current.person_id
    @document.person_update_id = Current.person_id

    if @document.save
      redirect_to resource_show_path, success: "#{resource_document_label.upcase_first} created."
    else
      render :edit, status: :unprocessable_entity
    end
  rescue ActiveRecord::RecordNotUnique
    # Two first saves at the same moment: both passed the uniqueness check, and
    # the index refused the second.
    @document.errors.add(:base, "Someone saved this document at the same moment. " \
                                "Open it again to see their text before you change it.")
    render :edit, status: :unprocessable_entity
  end

  # Only the body is editable: the description stays as the first save set it.
  def update
    @document = find_resource_document
    return resource_document_gone unless @document
    return editor_not_loaded unless resource_document_params.key?(:body)

    @document.body = submitted_body
    @document.person_update_id = Current.person_id if @document.changed?

    if @document.save
      redirect_to resource_show_path, success: "#{resource_document_label.upcase_first} updated."
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    @document = find_resource_document
    return resource_document_gone unless @document

    @document.audit_reason = "Resource document deletion"
    @document.destroy!
    redirect_to resource_show_path, success: "#{resource_document_label.upcase_first} deleted."
  end

  private

  def authorize_resource_management
    return if can_manage_resource?

    not_authorized_redirect("You are not authorized to manage the #{resource_document_label}.")
  end

  # The one document the entity publishes, if it has been written.
  def find_resource_document = Document.find_by(Document.association_for(resource_entity))

  def scaffold_resource_document
    Document.new(**Document.association_for(resource_entity), description: resource_entity.build_resource_title)
  end

  def resource_document_gone
    redirect_to resource_show_path, error: "The #{resource_document_label} no longer exists."
  end

  # The editor is a form control only once its script has run, and it is this
  # form's only field. A form sent before then carries no document at all, which
  # `params.expect` answers with a 400. Read leniently instead, so that the
  # actions can tell "nothing was sent" from "an empty text was sent".
  def resource_document_params
    scoped_params(:document, :body)
  end

  # What was typed, cleaned on the way in. The people who may write a resource
  # document are not admins. The read pages clean it again on the way out, for
  # documents written before this app existed.
  def submitted_body
    helpers.rich_text(resource_document_params[:body]).to_s
  end

  # Nothing was saved and nothing is lost: the editor comes back, with what
  # happened said plainly.
  def editor_not_loaded
    flash.now[:error] = "The editor was still loading, so nothing was saved. " \
                        "Wait for its toolbar to appear, then save again."
    render :edit, status: :unprocessable_entity
  end
end
