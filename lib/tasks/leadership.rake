# frozen_string_literal: true

namespace :leadership do
  desc "Import historical Ranger Leadership Ledger rows from an .xlsx workbook (dry run by default; COMMIT=1 saves; use FILE=path when the path contains a comma)"
  task :import, [:file] => :environment do |_task, args|
    path = args[:file].presence || ENV["FILE"].presence
    abort "Provide a workbook path: bin/rails \"leadership:import[/path/to/file.xlsx]\" or FILE=/path/to/file.xlsx (use FILE= when the path contains a comma)." if path.blank?

    puts LeadershipLedgerImport.new(path, commit: ENV["COMMIT"] == "1").run
  rescue LeadershipLedgerImport::Error => e
    abort e.message
  end
end
