# frozen_string_literal: true

# A signed-in person who works fast. Writes applications and asks for quotes until standard input closes, then prints what
# came back. Runs in a pod outside the platform: ruby load.rb http://web... AGENCY EMAIL PASSWORD
require "date"
require "json"
require "net/http"
require "securerandom"

SITE = URI(ARGV[0])
AGENCY, EMAIL, PASSWORD = ARGV.drop(1)
APPLICATION = {
  business_name: "Bea's Bistro", line: "gl", state: "NY", class_code: "2022-722511", kind: "new_business", effective_on: (Date.today + 30).iso8601,
  revenue: 800_000, payroll: 200_000, employees: 9, founded_on: "2015-04-01", owned_since: "2015-04-01", loss_count_3y: 0, loss_total_3y: 0,
  building_cover: false, liquor_pct: 20
}.freeze

def connection
  Net::HTTP.new(SITE.host, SITE.port).tap do |http|
    http.open_timeout = http.read_timeout = http.write_timeout = 5
    http.max_retries = 0
  end
end

def token
  cookie = nil
  ask = lambda do |request|
    request["Cookie"] = cookie if cookie
    answer = connection.request(request)
    cookie = answer["Set-Cookie"].to_s[/_underpin=[^;]+/] || cookie
    answer.body
  end
  form = ask.(Net::HTTP::Get.new("/sign_in"))[/name="authenticity_token" value="([^"]+)"/, 1]
  sign_in = Net::HTTP::Post.new("/sign_in")
  sign_in.set_form_data(agency: AGENCY, email: EMAIL, password: PASSWORD, authenticity_token: form)
  ask.(sign_in)
  session = Net::HTTP::Post.new("/session/token")
  session["X-CSRF-Token"] = ask.(Net::HTTP::Get.new("/"))[/name="csrf-token" content="([^"]+)"/, 1]
  session.set_form_data(audience: "v2")
  JSON.parse(ask.(session)).fetch("access_token")
end

HEADERS = { "Authorization" => "Bearer #{token}", "Content-Type" => "application/json" }.freeze

def post(http, path, body, expected)
  answer = http.post("/api/v2/#{path}", JSON.generate(body), HEADERS.merge("Idempotency-Key" => SecureRandom.uuid))
  raise "status #{answer.code}" unless answer.code == expected

  JSON.parse(answer.body)
end

seen = { requests: 0, failed: 0, slowest_ms: 0, errors: Hash.new(0) }
lock = Mutex.new
stop = false
# Half keep their connection, half open a new one for each request: a leaving pod can lose either kind.
workers = Array.new(6) do |number|
  Thread.new do
    http = connection
    counted = lambda do |path, body, expected|
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      begin
        http.start unless !number.even? || http.started?
        answer = post(http, path, body, expected)
      rescue StandardError => error
        http.finish if http.started?
        http = connection
      end
      took = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round
      lock.synchronize do
        seen[:requests] += 1
        seen[:slowest_ms] = [seen[:slowest_ms], took].max
        if error
          seen[:failed] += 1
          seen[:errors][error.is_a?(RuntimeError) ? error.message : error.class.name] += 1
        end
      end
      answer
    end
    until stop
      application = counted.("applications", APPLICATION, "201")
      counted.("applications/#{application["id"]}/quotes", {}, "202") if application
      sleep 0.05
    end
  end
end
puts "running"
$stdout.flush
$stdin.read
stop = true
workers.each(&:join)
puts JSON.generate(seen)
