# frozen_string_literal: true

require "ostruct"

class Agreements
  TERM_LIFETIME = "lifetime" # stored in person_agreement with year = 0
  TERM_ANNUAL = "annual" # stored in person_agreement with the event year

  # A document list available to most Rangers and Applicants.
  #
  # key: the document tag identifier (see Document)
  # term: indicates the agreement is lifetime (year 0) or annual (event year)
  # setting: the Clubhouse setting indicating if the document is available to sign by all non-auditor accounts.
  # role: the role (raw, before the NDA wipe) the person must hold to see or sign the document.
  #
  # NOTE: if no setting is present, the document is available at all times.

  DOCUMENTS = {
    Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG => {
      term: TERM_LIFETIME
    },

    Document::MOTORPOOL_POLICY_TAG => {
      term: TERM_ANNUAL,
      setting: Setting::MOTOR_POOL_PROTOCOL_ENABLED
    },

    Document::PERSONAL_VEHICLE_AGREEMENT_TAG => {
      term: TERM_ANNUAL
    },

    Document::RADIO_CHECKOUT_AGREEMENT_TAG => {
      setting: Setting::RADIO_CHECKOUT_AGREEMENT_ENABLED,
      term: TERM_ANNUAL
    },

    Document::SANDMAN_AFFIDAVIT_TAG => {
      term: TERM_ANNUAL
    },

    Document::DEPT_NDA_TAG => {
      term: TERM_ANNUAL,
      role: Role::EVENT_MANAGEMENT # Only show if the effective role has been granted
    }
  }.freeze

  # Retrieve all available agreements the person may see but not necessarily sign (yet).
  #
  # @param [Person] person
  # @param [Integer] year viewed year for annual agreements, defaults to the current year
  # @param [Boolean] include_hidden include documents failing the visibility rules (admin view)
  # @return [Array<OpenStruct>]
  def self.retrieve(person, year: Current.year, include_hidden: false)
    agreements = []
    authorization_types = PersonAuthorization.types_for(person.id, year)
    signatures = PersonAgreement.where(person_id: person.id, year: [PersonAgreement::LIFETIME_YEAR, year].uniq)
                                .includes(:signed_by)
                                .index_by { |row| [row.agreement_tag, row.year] }

    DOCUMENTS.each do |tag, paper|
      term = paper[:term]

      visible = is_document_visible?(tag, paper, person, year, authorization_types:)
      next unless visible || include_hidden

      document = Document.find_agreement(tag)
      next unless document

      agreement_year = (term == TERM_LIFETIME) ? PersonAgreement::LIFETIME_YEAR : year
      signature = signatures[[tag, agreement_year]]

      agreements << OpenStruct.new(
        tag:,
        title: document.description,
        term:,
        signed: signature.present?,
        signature:,
        available: can_sign_document?(person, tag),
        visible:
      )
    end

    # Sort priority is available & unsigned, unavailable, signed
    agreements.sort_by { |a| [a.signed ? 1 : 0, a.available ? 0 : 1, a.title] }
  end

  # Digitally sign an agreement
  #
  # @param [Person] person
  # @param [String] tag
  # @param [Document, nil] document the document shown when the member signed
  # @raise [ActiveRecord::RecordNotFound, ArgumentError]
  def self.sign_agreement(person, tag, document: Document.find_agreement(tag))
    paper = DOCUMENTS[tag]
    raise ActiveRecord::RecordNotFound, "Agreement not found" unless paper

    unless can_sign_document?(person, tag)
      raise ArgumentError, "Document not available to sign"
    end

    write_signature(person:, tag:, paper:, signed: true, actor: person, target_person_id: nil,
                    agreement_version: document&.updated_at)
  end

  # Administratively set or clear an agreement signature for the current year.
  # Bypasses the availability check — this is for corrections; the person signs
  # for themself through sign_agreement.
  #
  # @param [Person] person
  # @param [String] tag
  # @param [Boolean] signed
  def self.admin_set_signature(person, tag, signed)
    paper = DOCUMENTS[tag]
    raise ActiveRecord::RecordNotFound, "Agreement not found" unless paper

    flag = signed ? true : false
    write_signature(person:, tag:, paper:, signed: flag,
                    actor: Current.person, target_person_id: person.id,
                    agreement_version: flag ? Document.find_agreement(tag)&.updated_at : nil)
  end

  # Check to see if an agreement has been signed.
  #
  # @param [Person] person
  # @param [String] tag
  # @param [Integer] year
  # @return [Boolean]
  # @raise [ActiveRecord::RecordNotFound]
  def self.did_sign_document?(person, tag, year: Current.year)
    paper = DOCUMENTS[tag]
    raise ActiveRecord::RecordNotFound, "Document tag not found" unless paper

    agreement_year = (paper[:term] == TERM_LIFETIME) ? PersonAgreement::LIFETIME_YEAR : year
    PersonAgreement.exists?(person_id: person.id, agreement_tag: tag, year: agreement_year)
  end

  # Check to see if the agreement can be signed.
  #
  # @param [Person] person
  # @param [String] tag
  # @return [Boolean]
  # @raise [ArgumentError]
  def self.can_sign_document?(person, tag)
    paper = DOCUMENTS[tag]
    raise ArgumentError, "Document tag not found" unless paper

    role = paper[:role]
    return false if role && !person.has_raw_role?(role)

    setting_name = paper[:setting]
    setting_name ? Setting.get_value(setting_name) : true
  end

  # Is the document visible? (however, it may not be ready to be signed)
  #
  # @param [String] tag
  # @param [Hash] doc
  # @param [Person] person
  # @param [Integer] year
  # @param [Set<String>, nil] authorization_types preloaded PersonAuthorization.types_for
  # @return [Boolean]
  def self.is_document_visible?(tag, doc, person, year, authorization_types: nil)
    role = doc[:role]
    return false if role && !person.has_raw_role?(role)

    if tag == Document::SANDMAN_AFFIDAVIT_TAG
      # Document becomes visible when the Sandman schedule has been published, and if the person is
      # a Ranger.
      return Person::ACTIVE_STATUSES.include?(person.status) &&
             Slot.have_active_for_position([Position::SANDMAN_TRAINING, Position::SANDMAN], year:)
    elsif tag == Document::PERSONAL_VEHICLE_AGREEMENT_TAG
      types = authorization_types || PersonAuthorization.types_for(person.id, year)
      return types.include?(PersonAuthorization::PERSONAL_VEHICLE) &&
             types.include?(PersonAuthorization::ORG_VEHICLE_INSURANCE)
    end

    true
  end

  def self.write_signature(person:, tag:, paper:, signed:, actor:, target_person_id:, agreement_version:)
    year = (paper[:term] == TERM_LIFETIME) ? PersonAgreement::LIFETIME_YEAR : Current.year
    key = { person_id: person.id, agreement_tag: tag, year: }

    PersonAgreement.transaction do
      existing = PersonAgreement.find_by(key)

      if signed
        next if existing

        PersonAgreement.create!(
          person:,
          agreement_tag: tag,
          year:,
          signed_at: Current.time,
          signed_by_id: actor&.id,
          agreement_version:
        )
      else
        next unless existing

        existing.destroy!
      end

      ActionLog.record(actor, "agreement-signature", nil, { tag:, signature: signed }, target_person_id)
    end
  rescue ActiveRecord::RecordNotUnique
    nil
  end
  private_class_method :write_signature
end
