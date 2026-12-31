# frozen_string_literal: true

# Builds the image and asks it the same questions over HTTP and through the Lambda runtime interface emulator.
# Needs Docker. Run: ruby appetite/test/image_check.rb
require "digest"
require "json"
require "minitest/autorun"
require "net/http"
require "open3"

class ImageCheck < Minitest::Test
  APPETITE = File.expand_path("..", __dir__)
  IMAGE = "underpin-appetite"
  EMULATED = "underpin-appetite-emulated"
  NAME = "underpin-appetite-check-#{Process.pid}".freeze
  HISTORY = JSON.parse(File.read(File.join(APPETITE, "rulebooks/history.json")))
  EMULATOR = {
    "arm64" => ["aws-lambda-rie-arm64", "65ade4687c22c308ff7acac6974d088d8aafaadea59e61985a083bad86f921d2"],
    "amd64" => ["aws-lambda-rie", "5ccd1df155e92aa3eb055e60fba492afdebf424626a7983b13a39aa5c2b71616"]
  }.freeze
  FACTS = {
    carrier: "velloway", line: "bop", state: "FL", class_code: "2022-541511", kind: "new_business",
    quoted_on: 2_461_390, effective_on: 2_461_407, revenue: 800_000, payroll: nil, employees: 8, power_units: nil,
    years_in_business: 14, years_owned: 14, owner_trade_years: 20, loss_count_3y: 0, loss_total_3y: 0,
    building_cover: false, building_age: nil, systems_age: nil, sprinklered: nil, coast_feet: nil,
    online_pct: 5, liquor_pct: 0, has_prior_wc: true
  }.freeze

  def self.docker(*arguments, input: "")
    output, status = Open3.capture2e("docker", *arguments, stdin_data: input)
    raise "docker #{arguments.first}: #{output}" unless status.success?

    output.strip
  end

  def self.images
    @images ||= begin
      docker("build", "--quiet", "--tag", IMAGE, APPETITE)
      file, sha = EMULATOR.fetch(docker("image", "inspect", "--format", "{{.Architecture}}", IMAGE))
      url = "https://github.com/aws/aws-lambda-runtime-interface-emulator/releases/download/v1.38/#{file}"
      docker("build", "--quiet", "--tag", EMULATED, "-", input: <<~DOCKERFILE)
        FROM #{IMAGE}
        ADD --checksum=sha256:#{sha} --chmod=755 #{url} /emulator
      DOCKERFILE
    end
  end

  def docker(...) = self.class.docker(...)

  def setup
    self.class.images
    @name = "#{NAME}-#{name.delete_prefix("test_")[0, 12]}"
  end

  def teardown
    docker("rm", "--force", @name)
  end

  # As a cluster would run it: no root, no writable disk, no capabilities.
  def start(*command, image:, options: [])
    docker("run", "--detach", "--name", @name, "--publish", "127.0.0.1::8080", "--read-only", "--cap-drop", "ALL",
           "--security-opt", "no-new-privileges", *options, image, *command)
    @port = Integer(docker("port", @name, "8080/tcp").lines.first[/\d+\s*\z/])
  end

  def post(path, body)
    Net::HTTP.start("127.0.0.1", @port, read_timeout: 20) { |http| http.post(path, JSON.generate(body), "content-type" => "application/json") }
  end

  def until_ready
    60.times do
      return yield
    rescue SystemCallError, IOError, Net::ReadTimeout
      sleep 0.25
    end
    flunk "no answer: #{docker("logs", @name)}"
  end

  def answer(version, outcome, reason)
    { "rulebook" => HISTORY[version - 1]["id"], "outcome" => outcome, "field" => nil, "reason" => reason,
      "evaluator_source" => Digest::SHA256.hexdigest(%w[evaluator inputs].map { |name| File.binread(File.join(APPETITE, "lib/appetite/#{name}.rb")) }.join) }
  end

  def test_http_as_kubernetes_starts_it
    start(image: IMAGE)
    ready = until_ready { Net::HTTP.get_response("127.0.0.1", "/readyz", @port) }
    old = post("/v1/decisions", { rulebook: HISTORY[0]["id"], facts: FACTS })
    new = post("/v1/decisions", { rulebook: HISTORY[12]["id"], facts: FACTS })
    unknown = post("/v1/decisions", { rulebook: "0" * 64, facts: FACTS })

    assert_equal ["200", 13], [ready.code, JSON.parse(ready.body)["rulebooks"]]
    assert_equal answer(1, "not_offered", "state_not_open_yet"), JSON.parse(old.body)
    assert_equal answer(13, "accept", "within_appetite"), JSON.parse(new.body)
    assert_equal ["409", "unknown_rulebook"], [unknown.code, JSON.parse(unknown.body)["code"]]
    assert_equal "10001", docker("exec", @name, "id", "-u")

    lines = docker("logs", @name).lines.grep(/\A\{/).map { |line| JSON.parse(line) }
    assert_equal %w[not_offered accept], lines.first(2).map { |line| line["outcome"] }
  end

  def test_it_stops_when_it_is_asked_to
    start(image: IMAGE)
    until_ready { Net::HTTP.get_response("127.0.0.1", "/healthz", @port) }
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    docker("stop", "--time", "25", @name)

    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 20
    refute_equal "137", docker("inspect", "--format", "{{.State.ExitCode}}", @name)
  end

  def test_lambda_through_the_emulator
    start("bundle", "exec", "aws_lambda_ric", "lambda.Appetite::Lambda.call", image: EMULATED,
          options: ["--entrypoint", "/emulator", "--tmpfs", "/tmp"])
    call = lambda do |rulebook|
      event = { version: "2.0", rawPath: "/v1/decisions", headers: {}, isBase64Encoded: false,
                requestContext: { http: { method: "POST", path: "/v1/decisions" } },
                body: JSON.generate({ rulebook: rulebook, facts: FACTS }) }
      JSON.parse(post("/2015-03-31/functions/function/invocations", event).body)
    end
    old = until_ready { call.(HISTORY[0]["id"]) }

    assert_equal [200, answer(1, "not_offered", "state_not_open_yet")], [old["statusCode"], JSON.parse(old["body"])]
    assert_equal answer(13, "accept", "within_appetite"), JSON.parse(call.(HISTORY[12]["id"])["body"])
    assert_equal 409, call.("0" * 64)["statusCode"]
  end
end
