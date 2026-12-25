# frozen_string_literal: true

# Records one signed agreement for each callsign on the list through
# Agreements.admin_set_signature so both person_agreement and the
# `agreement-signature` action log are written.
class BulkUpload::AgreementSignatureHandler < BulkUpload::Handler
  # Action id to document tag. Action ids keep their existing bulk-history
  # spellings while Agreements keys on the document tag.
  TAGS = {
    "sandman_affidavit" => Document::SANDMAN_AFFIDAVIT_TAG,
    "signed_motorpool_agreement" => Document::MOTORPOOL_POLICY_TAG
  }.freeze

  def initialize(...)
    super
    @tag = TAGS[action.id]
    @paper = @tag && Agreements::DOCUMENTS[@tag]
    return if @paper

    raise ArgumentError, "#{self.class} cannot record agreement [#{action.id}]"
  end

  def preload(entries)
    @signed_ids = PersonAgreement.signed_person_ids(@tag, year, ids(entries))
  end

  def decide(entry)
    return entry.decide(:invalid, "This action takes a callsign only") unless bare?(entry)
    return entry.decide(:no_change, "Already recorded for #{year}") if signed?(entry)

    entry.decide(:change)
  end

  # entry.person's four-column projection is enough: admin_set_signature reads
  # nothing off the person but its id.
  def apply(entry)
    Agreements.admin_set_signature(entry.person, @tag, true)
  end

  private

  def signed?(entry) = @signed_ids.include?(entry.person.id)
end
