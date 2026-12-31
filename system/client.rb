# frozen_string_literal: true

require "json"
require "net/http"
require "securerandom"
require_relative "load"

# Every request that was sent, and what became of it. A failure is anything that a client did not have to expect.
class Log
  Request = Data.define(:due, :kind, :seconds, :failure, :path) do
    def initialize(path: nil, **) = super
  end

  def initialize
    @requests = []
    @lock = Mutex.new
  end

  def add(...)
    request = Request.new(...)
    @lock.synchronize { @requests << request }
    @say&.call("FAILED: #{request.kind} #{request.path}: #{request.failure}, after #{request.seconds.round(2)} s") if request.failure
  end

  # Tells of each failure at once, and once a minute how long everything took that ended since the last time, so that nothing
  # hides between the steps of a run.
  def tell(every: 60, &say)
    @say = say
    @minutes = Thread.new do
      told = 0
      loop do
        sleep every
        ended = all.drop(told)
        told += ended.size
        say.call("since the last such line: #{Log.words(Log.summary(ended))}")
      end
    end
  end

  def hush = @minutes&.kill

  def all = @lock.synchronize { @requests.dup }
  def failures = all.select(&:failure)

  # Times of the requests that were due in this span.
  def between(from, to) = Log.summary(all.select { |request| request.due >= from && request.due < to })

  def self.summary(requests)
    times = requests.map(&:seconds).sort
    { requests: requests.size, failed: requests.count(&:failure), p50_ms: percentile(times, 50), p95_ms: percentile(times, 95),
      p99_ms: percentile(times, 99), max_ms: percentile(times, 100) }
  end

  def self.words(times)
    "#{times[:requests].to_s.rjust(5)} requests, #{times[:failed]} failed, half within #{times[:p50_ms]} ms, 95 % within #{times[:p95_ms]}, 99 % within #{times[:p99_ms]}, slowest #{times[:max_ms]}"
  end

  # The smallest time that at least so many percent did not exceed.
  def self.percentile(sorted, percent)
    return if sorted.empty?

    (sorted[(sorted.size * percent / 100.0).ceil.clamp(1, sorted.size) - 1] * 1_000).round(1)
  end
end

# HTTP over connections that stay open, one for each thread. Nothing is sent a second time: Net::HTTP would repeat a GET
# on its own, and a failure would be gone.
class Client
  URL = URI(ENV.fetch("WEB_URL", "http://web:7501"))
  TIMEOUT = 10
  Answer = Data.define(:status, :body, :cookie, :text)
  NOTHING = Answer.new(status: nil, body: {}, cookie: nil, text: "")

  def initialize(log)
    @log = log
  end

  # `expect`: the statuses that are right here. The block may look closer and return what is wrong.
  def ask(kind, method, path, due: Load.now, headers: {}, body: nil, expect: [200])
    answer, failure = begin
      send_once(method, path, headers, body).then { |got| [got, expect.include?(got.status) ? nil : "#{got.status} #{got.body["code"]}".strip] }
    rescue SystemCallError, IOError, Timeout::Error, SocketError, Net::ProtocolError, Net::HTTPBadResponse => e
      drop
      [NOTHING, e.class.name]
    end
    seconds = Load.now - due
    failure ||= yield(answer) if block_given?
    @log.add(due:, kind:, seconds:, failure:, path: "#{method.upcase} #{path}")
    answer
  end

  private

  def send_once(method, path, headers, body)
    request = Net::HTTP.const_get(method).new(path, { "Host" => "localhost", "Accept" => "application/json" }.merge(headers))
    request.body = body.is_a?(Hash) ? JSON.generate(body) : body
    request["Content-Type"] ||= "application/json" if body
    got = connection.request(request)
    json = got["Content-Type"].to_s.include?("json") ? JSON.parse(got.body) : {}
    Answer.new(status: got.code.to_i, body: json, cookie: got["Set-Cookie"].to_s[/_underpin=[^;]+/], text: got.body.to_s)
  end

  def connection
    Thread.current[:connection] ||= Net::HTTP.new(URL.host, URL.port).tap do |http|
      http.open_timeout = http.read_timeout = http.write_timeout = TIMEOUT
      http.max_retries = 0
      http.keep_alive_timeout = 15
      http.start
    end
  end

  def drop
    Thread.current[:connection]&.finish
  rescue IOError
    nil
  ensure
    Thread.current[:connection] = nil
  end
end

# A person at a browser: a cookie, and the tokens that the web app gives out.
class Person
  HTML = { "Accept" => "text/html" }.freeze
  FORM = { "Content-Type" => "application/x-www-form-urlencoded" }.freeze

  attr_reader :agency, :email, :cookie

  # `file`: what `up` wrote down, one person on each line.
  def self.all(client, file = ENV.fetch("PEOPLE", "/tmp/people.jsonl"))
    File.readlines(file).map { |line| new(client, JSON.parse(line, symbolize_names: true)) }
  end

  def initialize(client, facts)
    @client = client
    @facts = facts
    @agency, @email = facts.values_at(:agency, :email)
  end

  def role = @facts[:role]
  def seller? = @facts.key?(:agent)

  def sign_in
    page = @client.ask(:sign_in, :Get, "/sign_in", headers: HTML)
    @cookie = page.cookie
    form = { agency:, email:, password: @facts.fetch(:password), authenticity_token: page.text[/name="authenticity_token" value="([^"]+)"/, 1] }
    signed_in = submit(:sign_in, "/sign_in", form, expect: [302])
    raise "#{email} cannot sign in: #{signed_in.status}" unless signed_in.status == 302

    # The first page after it puts the secret behind the form tokens into the cookie.
    home = @client.ask(:sign_in, :Get, "/", headers: { "Cookie" => signed_in.cookie, **HTML })
    @cookie = home.cookie || signed_in.cookie
    @csrf = home.text[/name="csrf-token" content="([^"]+)"/, 1]
    self
  end

  def submit(kind, path, form, expect:)
    @client.ask(kind, :Post, path, headers: { "Cookie" => cookie, **HTML, **FORM }, body: URI.encode_www_form(form), expect:)
  end

  # For the page of a new rulebook: read the list, press the button.
  def approve(rulebook)
    page = @client.ask(:approval, :Get, "/rulebooks/#{rulebook}", headers: { "Cookie" => cookie, **HTML })
    path = "/rulebooks/#{rulebook}/approval"
    # Each form has a token that is good for that form only, and the page also has the one for signing out.
    form = page.text[%r{<form[^>]*action="#{path}".*?</form>}m].to_s
    digest, token = %w[digest authenticity_token].map { |name| form[/<input[^>]*name="#{name}"[^>]*>/].to_s[/value="([^"]+)"/, 1] }
    submit(:approval, path, { digest:, authenticity_token: token }, expect: [302])
  end

  # Tokens live for minutes, so they are fetched again long before that.
  def refresh
    # The token to hand to an agent has an audience of its own where the monolith knows one.
    handed_over = token(audience: "agents", agent: "quoting-agent", expect: [200, 422]) || token(audience: "v2", agent: "quoting-agent")
    form = { grant_type: "urn:ietf:params:oauth:grant-type:token-exchange", subject_token: handed_over, audience: "underpin:v2",
             subject_token_type: "urn:ietf:params:oauth:token-type:access_token", scope: "applications:read applications:write quotes:run quotes:read" }
    basic = ["quoting-agent:#{@facts.fetch(:agent_secret)}"].pack("m0")
    agent = @client.ask(:token, :Post, "/oauth/token", body: URI.encode_www_form(form),
                                                       headers: { "Authorization" => "Basic #{basic}", **FORM })
    @tokens = { person: token(audience: "v2"), agent: agent.body["access_token"], v1: token(audience: "v1") }
  end

  def bearer(who) = { "Authorization" => "Bearer #{@tokens.fetch(who)}" }
  def v1 = { "X-Auth-Token" => @tokens.fetch(:v1) }

  private

  def token(expect: [200], **form)
    @client.ask(:token, :Post, "/session/token", headers: { "Cookie" => cookie, "X-CSRF-Token" => @csrf, **FORM }, body: URI.encode_www_form(form), expect:).body["access_token"]
  end
end
