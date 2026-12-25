# frozen_string_literal: true

class Me::AgreementsController < ApplicationController
  layout "me"

  before_action :retrieve_agreements
  before_action :find_agreement, only: [:show, :sign]

  def index
    @signed_count = @agreements.count(&:signed)
    @total_count = @agreements.size
    @pending_count = @agreements.count { |a| a.available && !a.signed }
    # The teams that publish a document, read on Me › Team Document. Never a body
    # (Document.listed_for_teams).
    teams = current_user.team.order(:title)
    published = Document.listed_for_teams(teams)
    @publishing_teams = teams.select { |team| published.key?(team.id) }
  end

  def show
  end

  def sign
    if params[:version].blank? || params[:version].to_s != @document.updated_at.to_i.to_s
      redirect_to me_agreement_path(@agreement.tag),
                  error: "This agreement changed after you opened it. Read it again before you sign."
      return
    end

    Agreements.sign_agreement(current_user, @agreement.tag, document: @document)
    redirect_to me_agreement_path(@agreement.tag), success: "Agreement signed."
  end

  private

  def retrieve_agreements
    @agreements = Agreements.retrieve(current_user)
  end

  def find_agreement
    tag = params.expect!(:id)
    @agreement = @agreements.find { |agreement| agreement.tag == tag }

    unless @agreement
      redirect_to me_agreements_path, error: "Agreement was not found."
      return false
    end

    unless @agreement.available
      redirect_to me_agreements_path, error: "Agreement is not available at this time."
      return false
    end

    @document = Document.find_agreement(@agreement.tag)
    unless @document
      redirect_to me_agreements_path, error: "Agreement document was not found."
      return false
    end

    true
  end
end
