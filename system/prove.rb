# frozen_string_literal: true

require "tmpdir"
require_relative "../proof/certify"

# ../underpin prove: makes every certificate anew and compares it with the one that is committed. A committed file is
# replaced only when more than its date is different. Then asks, for each later rulebook, whether it changes what it is meant to.
HISTORY = JSON.parse(File.read(File.join(Proof::ROOT, "appetite/rulebooks/history.json")))
undated = ->(file) { File.exist?(file) ? JSON.parse(File.read(file)).except("checked_at") : nil }

old = Dir.mktmpdir do |folder|
  $move, $changes = Proof.certify(out: folder)
  # What was not made this time is no longer true.
  gone = Dir[File.join(Proof::ROOT, "reports/certificates/*.json")].reject { |file| File.exist?(File.join(folder, "certificates", File.basename(file))) }
  FileUtils.rm(gone)
  gone.map { |file| File.basename(file) } + Dir["#{folder}/**/*.json"].filter_map do |fresh|
    committed = File.join(Proof::ROOT, "reports", fresh.delete_prefix("#{folder}/"))
    next if undated.(fresh) == undated.(committed)

    FileUtils.mkdir_p(File.dirname(committed))
    FileUtils.cp(fresh, committed)
    File.basename(committed)
  end
end
puts old.empty? ? "the committed certificates say the same" : "written anew or removed, because they differed: #{old.join(", ")}"

chain = $changes.map { |change| [change[:before], change[:rulebook]] } == HISTORY.each_cons(2).map { |pair| pair.map { |version| version["id"] } }
# The other way round, by trying: 60,000 applicants for each change, and none outside what its reason names gets another answer.
tried = system({ "RUBYOPT" => nil }, "ruby", File.join(Proof::ROOT, "test/appetite/versions_test.rb"), out: File::NULL)
puts "every later rulebook changes answers only where its reason says: #{chain && tried ? "yes" : "NO"}"

results = {
  equal_before_switch: { pass: $move[:equal] && old.empty?, paths: $move[:paths], committed_certificates_are_current: old.empty? },
  quirk_fixes_scoped: { pass: chain && tried && $changes.none? { |change| change[:equal] }, rulebooks: $changes.size, regions: $changes.sum { |change| change[:regions].size } }
}
File.write("/tmp/results.json", JSON.generate(results))
exit(results.values.all? { |one| one[:pass] } ? 0 : 1)
