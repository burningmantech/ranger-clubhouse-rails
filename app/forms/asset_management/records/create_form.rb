# frozen_string_literal: true

module AssetManagement
  module Records
    class CreateForm
      include ActiveModel::Model
      include ActiveModel::Attributes

      BARCODE_SEGMENT_PATTERN = /\A(.*?)(\d+)(\D*)\z/
      # The most assets one submit creates: every copy is its own insert and
      # audit row inside one transaction.
      MAX_COPIES = 1_000

      attribute :type, :string
      attribute :barcode, :string
      attribute :description, :string
      attribute :entity_assignment, :string
      attribute :shift_only, :boolean, default: true
      attribute :asset_group_id, :integer
      # A string, not :datetime: the typed text is checked as typed (see
      # expires_at_must_be_readable) and shown back as typed.
      attribute :expires_at, :string
      attribute :order_number, :string
      attribute :notes, :string
      attribute :copies, :string
      attribute :year, :integer

      validates :barcode, presence: true
      validates :type, presence: true
      validates :year, presence: true, numericality: { only_integer: true }
      validate :copies_must_be_a_positive_integer
      validate :barcode_must_include_a_numeric_segment, if: :multiple_copies_requested?
      validate :expires_at_must_be_readable

      attr_reader :created_assets

      def initialize(attributes = {})
        super(default_attributes.merge((attributes || {}).to_h))
        @created_assets = []
      end

      def self.model_name
        ActiveModel::Name.new(self, nil, "Asset")
      end

      def persisted?
        false
      end

      def save
        return false unless valid?

        @created_assets = []

        Asset.transaction do
          generated_barcodes.each do |generated_barcode|
            asset = Asset.new(asset_attributes.merge(barcode: generated_barcode))
            asset.save!
            @created_assets << asset
          end
        end

        true
      rescue ActiveRecord::RecordInvalid => e
        merge_asset_errors(e.record)
        @created_assets = []
        false
      end

      def created_count
        @created_assets.length
      end

      private

      def default_attributes
        {
          type: Asset::TYPE_RADIO,
          year: Current.year
        }
      end

      def cleaned_barcode
        barcode.to_s.strip
      end

      def copy_count
        copies.present? ? copies.to_i : 1
      end

      def multiple_copies_requested?
        copy_count > 1
      end

      def generated_barcodes
        return [cleaned_barcode] unless multiple_copies_requested?

        prefix, base_number, suffix, numeric_length = barcode_parts

        copy_count.times.map do |offset|
          "#{prefix}#{"%0#{numeric_length}d" % (base_number + offset)}#{suffix}"
        end
      end

      def barcode_parts
        matches = cleaned_barcode.match(BARCODE_SEGMENT_PATTERN)
        [
          matches[1],
          matches[2].to_i,
          matches[3],
          matches[2].length
        ]
      end

      def asset_attributes
        {
          type:,
          description:,
          entity_assignment:,
          shift_only:,
          asset_group_id:,
          expires_at:,
          order_number:,
          notes:,
          year:
        }
      end

      # Asset checks this too, but only once the form's own checks pass: checked
      # here, it is reported alongside them instead of on the next submit.
      def expires_at_must_be_readable
        return if Asset.readable_expiry?(expires_at)

        errors.add(:expires_at, Asset::EXPIRES_AT_UNREADABLE)
      end

      def copies_must_be_a_positive_integer
        return if copies.blank?

        if !copies.match?(/\A\d+\z/) || copies.to_i.zero?
          errors.add(:copies, "Copies must be a positive whole number.")
        elsif copies.to_i > MAX_COPIES
          errors.add(:copies, "Copies must be #{MAX_COPIES.to_fs(:delimited)} or fewer.")
        end
      end

      def barcode_must_include_a_numeric_segment
        return if cleaned_barcode.match?(BARCODE_SEGMENT_PATTERN)

        errors.add(:barcode, "The barcode must include a number when creating multiple copies.")
      end

      def merge_asset_errors(record)
        record.errors.each do |error|
          errors.add(error.attribute, error.message)
        end
      end
    end
  end
end
