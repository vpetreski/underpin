# frozen_string_literal: true

require "fileutils"
require_relative "routes"

# ../underpin break: one dollar in one rule of the service. Everything happens in a copy of the repository and with a service
# of its own, for an agency that nobody uses; the two agencies of the system notice nothing.
$stdout.sync = true
COPY = "/tmp/one-dollar"
RULEBOOK = "#{COPY}/appetite/rulebooks/v01.json"
ROUTE = %w[visitor quillhaven].freeze

def refused!(answer, reason)
  puts "   the lever: #{answer[:message] || answer}"
  @wrong = true unless answer[:refused] == reason
end

FileUtils.rm_rf(COPY)
FileUtils.cp_r("/app", COPY)
right = File.read(RULEBOOK)
File.write(RULEBOOK, right.sub("750000", "749999"))

puts "1. Quillhaven looks at a payroll above 750,000 dollars. In the new service it now says 749,999."
broken = Lever.new(COPY, env: { "PROOF_ROOT" => COPY, "APPETITE_URL" => "http://dollar:8080" })
refused!(broken.forward(*ROUTE, "legacy"), "proof_missing")

puts "2. So somebody runs the proof again, for the rule as it is now."
program = <<~RUBY
  require "./proof/certify"
  old, new = [-> { Proof.legacy }, -> { Proof.service(ARGV[0]) }].map { |job| Thread.new(&job) }.map { |thread| Underpin::Diagram.from(thread.value) }
  certificate = Proof.certificate(old, new, ARGV[0])
  Proof.write("reports/certificate.json", certificate)
  puts JSON.generate(certificate)
RUBY
certificate = JSON.parse(IO.popen({ "RUBYOPT" => nil, "BUNDLE_GEMFILE" => nil }, ["ruby", "-e", program, RULEBOOK], chdir: COPY, &:read))
who = certificate.fetch("witness") || abort("The proof did not find the dollar.")
facts = who["facts"]
puts "   Not equal. The smallest applicant who would get another answer: #{facts["carrier"]}, #{facts["line"]}, #{facts["state"]}, a payroll of #{facts["payroll"]} dollars.",
     "   Until now: #{who["before"]["outcome"]}. With the new service: #{who["after"]["outcome"]}."
refused!(broken.forward(*ROUTE, "legacy"), "proof_missing")
broken.close

puts "3. The dollar is put back. Nothing else is needed: the proof that is committed is about these bytes."
real = Lever.new
moved = real.forward(*ROUTE, "legacy")
puts "   the lever: #{moved[:routes] ? "legacy -> #{moved[:routes].first[:state]}" : moved[:message]}"
@wrong = true unless moved.dig(:routes, 0, :state) == "shadow"
real.back(*ROUTE, "shadow")
real.close

FileUtils.mkdir_p("/tmp/out")
File.write("/tmp/out/results.json", JSON.generate(
  one_dollar_locks_the_switch: { pass: !@wrong && who["facts"]["payroll"] == 750_000, payroll: who["facts"]["payroll"], before: who["before"]["outcome"], after: who["after"]["outcome"] }
))
exit(@wrong ? 1 : 0)
