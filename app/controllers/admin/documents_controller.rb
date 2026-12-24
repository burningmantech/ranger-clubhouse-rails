# frozen_string_literal: true

# The documents the Clubhouse displays elsewhere: agreements people sign, the
# contact and dashboard link sections, and the bookmark pages the kiosks show.
class Admin::DocumentsController < ApplicationController
  layout "admin"

  authorize_role Role::ADMIN

  before_action :set_document, only: [:body, :edit, :update, :destroy]
  before_action :set_owner_choices, only: [:new, :create, :edit, :update]

  def index
    @documents = Document.find_all.to_a
    @owner_titles = Document::RECORD_TYPES.index_with { |type| type.classify.constantize.pluck(:id, :title).to_h }
  end

  # Turbo frame target: renders one document the way the pages that display it
  # do. The list asks for these one at a time, so opening it does not render
  # every document at once.
  def body
    render layout: false
  end

  def new
    @document = Document.new
  end

  def create
    @document = Document.new(document_params)
    @document.person_create_id = Current.person_id
    @document.person_update_id = Current.person_id

    if @document.save
      redirect_to admin_documents_path, success: "“#{@document.description}” created."
      return
    end

    render :new, status: :unprocessable_entity
  end

  def edit
  end

  def update
    @document.assign_attributes(document_params)
    # Only a real change earns a new byline. Saving a form no one edited should
    # not make it look like someone rewrote the document.
    @document.person_update_id = Current.person_id if @document.changed?

    if @document.save
      redirect_to admin_documents_path, success: "“#{@document.description}” updated."
      return
    end

    render :edit, status: :unprocessable_entity
  end

  def destroy
    @document.destroy
    redirect_to admin_documents_path, success: "“#{@document.description}” deleted."
  end

  private

  def set_document
    @document = Document.find(params.expect!(:id))
  end

  # The teams and the positions a document can belong to. Only the training
  # positions have a page that shows one (Trainer Resources).
  def set_owner_choices
    trainings = Position.where(type: Position::TYPE_TRAINING).order(:title).select { |position| Training.training_position?(position) }

    @owner_choices = { Document::TYPE_TEAM => Team.order(:title), Document::TYPE_POSITION => trainings }
                     .transform_values { |records| records.map { |record| [record.title, record.id] } }
    offer_current_owner if @document&.record_type?
  end

  # A deleted team or position, or a position that is no longer a training, is on
  # neither list. The document keeps it until an Admin picks another, so its text
  # can still be saved.
  def offer_current_owner
    type = @document.association_type
    id = @document.association_key.to_i
    return if @owner_choices[type].any? { |_, choice| choice == id }

    title = type.classify.constantize.find_by(id:)&.title || "#{type.capitalize} deleted"
    @owner_choices[type].unshift([title, id])
  end

  def document_params
    params.expect(document: [:association_type, :association_key, :description, :body, :refresh_time])
  end
end
