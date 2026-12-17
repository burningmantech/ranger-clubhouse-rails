class FixNormalizedCallsigns < ActiveRecord::Migration[8.1]
  def change
    Person.in_batches(of: 1000) do |batch|
      batch.each do |person|
        person.update_column(:callsign_normalized, WordUtils.normalize_word(person.callsign))
      end
    end

    PersonFka.in_batches(of: 1000) do |batch|
      batch.each do |fka|
        fka.update_column(:fka, WordUtils.normalize_word(fka.fka))
      end
    end
  end
end
