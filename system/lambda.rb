# frozen_string_literal: true

# Runs inside the appetite image that carries the Lambda emulator: starts the service as Lambda would and asks it, for one
# applicant and every rulebook, what the evaluator beside it says. Prints one line, exit code 1 when an answer differs.
require "json"
require "net/http"
require "/var/task/lib/appetite/evaluator"

FACTS = {
  carrier: "velloway", line: "bop", state: "FL", class_code: "2022-541511", kind: "new_business", quoted_on: 2_461_390, effective_on: 2_461_407,
  revenue: 800_000, payroll: nil, employees: 8, power_units: nil, years_in_business: 14, years_owned: 14, owner_trade_years: 20, loss_count_3y: 0,
  loss_total_3y: 0, building_cover: false, building_age: nil, systems_age: nil, sprinklered: nil, coast_feet: nil, online_pct: 5, liquor_pct: 0, has_prior_wc: true
}.freeze

emulator = spawn("/emulator", "bundle", "exec", "aws_lambda_ric", "lambda.Appetite::Lambda.call", chdir: "/var/task", out: "/tmp/emulator.log", err: %i[child out])
at_exit { Process.kill("TERM", emulator) }

def invoke(rulebook)
  event = { version: "2.0", rawPath: "/v1/decisions", headers: {}, isBase64Encoded: false, requestContext: { http: { method: "POST", path: "/v1/decisions" } },
            body: JSON.generate({ rulebook:, facts: FACTS }) }
  answer = Net::HTTP.start("127.0.0.1", 8080, read_timeout: 20) { |http| http.post("/2015-03-31/functions/function/invocations", JSON.generate(event)) }
  JSON.parse(answer.body).then { |result| [result["statusCode"], JSON.parse(result["body"])] }
end

tries = 0
begin
  unknown = invoke("0" * 64)
rescue SystemCallError, IOError
  (tries += 1) < 80 ? (sleep(0.25) || retry) : abort("the emulator does not answer: #{File.read("/tmp/emulator.log")}")
end

facts = Appetite::Inputs.parse(JSON.parse(JSON.generate(FACTS)), class_codes: ["2022-541511"])
books = Dir["/var/task/rulebooks/v*.json"].sort.map { |file| Appetite::Rulebook.parse(File.binread(file)) }
wrong = books.reject do |book|
  right = { "rulebook" => book.id, **Appetite::Evaluator.new(book).decide(facts).to_h { |name, word| [name.to_s, word&.to_s] }, "evaluator_source" => Appetite::EVALUATOR_SOURCE }
  invoke(book.id) == [200, right]
end
abort "wrong: #{wrong.map(&:version)}, an unknown rulebook: #{unknown.first}" unless wrong.empty? && unknown.first == 409
puts "#{books.size} rulebooks answered through the Lambda emulator, an unknown one refused"
