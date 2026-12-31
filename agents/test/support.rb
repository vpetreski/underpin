# frozen_string_literal: true

require "base64"
require "json"
require "jwt"
require "minitest/autorun"
require "net/http"
require "pg"
require "rbconfig"
require "securerandom"
require_relative "../lib/agents"

# The real monolith and its database stand beside these tests, see script/test. Nothing here replaces a part of it.
MONOLITH = URI(ENV.fetch("MONOLITH_URL"))
AUDIENCE = "http://localhost:7580/mcp"
SEEDS = ENV.fetch("SEEDS").lines.map { |line| JSON.parse(line) }.to_h { |agency| [agency["agency"], agency] }

# A person at a browser, with cookies.
class Browser
  attr_reader :agency

  def initialize(agency, email: SEEDS.dig(agency, "email"), password: SEEDS.dig(agency, "password"))
    @agency = agency
    # Everyone sits at a desk of their own: the monolith limits how often one address may sign in.
    @address = "203.0.113.#{rand(1..254)}"
    get("/sign_in")
    answer = post("/sign_in", agency:, email:, password:)
    raise "no sign-in: #{answer.code}" unless answer.code == "302"
  end

  def get(path, **headers) = ask(Net::HTTP::Get.new(path), headers)

  def post(path, **form)
    request = Net::HTTP::Post.new(path)
    request.set_form_data(form)
    ask(request, { "X-CSRF-Token" => @csrf })
  end

  def sign_out = ask(Net::HTTP::Delete.new("/sign_out"), { "X-CSRF-Token" => page_token("/") })

  # What the person hands to an agent.
  def hand(agent: "quoting-agent", **more)
    page_token("/")
    answer = post("/session/token.json", audience: "agents", agent:, **more)
    answer.code == "200" ? JSON.parse(answer.body).fetch("access_token") : raise("no token: #{answer.code} #{answer.body}")
  end

  def own_token(audience)
    page_token("/")
    JSON.parse(post("/session/token.json", audience:).body).fetch("access_token")
  end

  def page_token(path) = get(path) && @csrf

  private

  def ask(request, headers)
    { "Cookie" => @cookie, "X-Forwarded-For" => @address, **headers }.compact.each { |name, value| request[name] = value }
    answer = Net::HTTP.start(MONOLITH.host, MONOLITH.port) { |http| http.request(request) }
    @cookie = answer["Set-Cookie"].to_s[/_underpin=[^;]+/] || @cookie
    @csrf = answer.body.to_s[/name="csrf-token" content="([^"]+)"/, 1] || @csrf
    answer
  end
end

# This server, as a process of its own.
class Running
  ALL = []
  LOG = File.expand_path("../tmp/agents-#{Process.pid}.log", __dir__)
  FIRST_PORT = 7580

  attr_reader :port

  def self.start(**settings)
    FileUtils.mkdir_p(File.dirname(LOG))
    new(FIRST_PORT + ALL.size, settings).tap { |server| ALL << server }
  end

  def initialize(port, settings)
    @port = port
    env = { "PORT" => port.to_s, "MONOLITH_URL" => MONOLITH.to_s, "WEB_URL" => MONOLITH.to_s, "AGENT_SECRET" => ENV.fetch("AGENT_SECRET"), "TOKEN_PUBLIC_KEY" => ENV.fetch("TOKEN_PUBLIC_KEY") }
    @pid = spawn(env.merge(settings.transform_keys(&:to_s)), "bundle", "exec", "puma", "--config", "puma.rb", chdir: File.expand_path("..", __dir__), out: [LOG, "a"], err: [LOG, "a"])
    at_exit { Process.kill("TERM", @pid) }
    100.times do
      return if Net::HTTP.get_response("127.0.0.1", "/up", port).code == "200"
    rescue SystemCallError
      sleep 0.1
    end
    raise "the server did not start: #{File.read(LOG)}"
  end

  # One JSON-RPC request in the form the specification shows.
  def ask(token, method, params = {}, headers = {})
    name = params[:name]
    body = { jsonrpc: "2.0", id: 1, method:, params: params.merge(_meta: { "io.modelcontextprotocol/protocolVersion" => Agents::VERSION, "io.modelcontextprotocol/clientCapabilities" => {} }) }
    request = Net::HTTP::Post.new("/mcp", { "Content-Type" => "application/json", "Accept" => "application/json, text/event-stream", "MCP-Protocol-Version" => Agents::VERSION,
                                            "Mcp-Method" => method, "Mcp-Name" => name, "Authorization" => token && "Bearer #{token}" }.merge(headers).compact)
    request.body = JSON.generate(body)
    Net::HTTP.start("127.0.0.1", port) { |http| http.request(request) }
  end

  # => what the tool gave back
  def tool(token, name, **arguments)
    answer = ask(token, "tools/call", { name:, arguments: })
    raise "#{name}: #{answer.code} #{answer.body}" unless answer.code == "200"

    result = JSON.parse(answer.body).fetch("result") { raise answer.body }
    result.fetch("structuredContent").merge("error" => result["isError"] ? true : nil).compact
  end
end

module World
  RESTAURANT = { business_name: "Bea's Bistro", line: "bop", state: "NY", class_code: "2022-722511", kind: "new_business", revenue: 800_000, payroll: 200_000, employees: 9,
                 founded_on: "2015-04-01", owned_since: "2015-04-01", owner_trade_years: 12, loss_count_3y: 0, loss_total_3y: 0, building_cover: false, online_pct: 0, liquor_pct: 20 }.freeze
  KEPT = {}

  def server = KEPT[:server] ||= Running.start
  def another_server = KEPT[:another] ||= Running.start
  def ana(agency = "harbor") = KEPT[[:ana, agency]] ||= Browser.new(agency)
  # One token for each part of the work: they live for ten minutes and the calls of each are counted.
  def token(agency = "harbor") = KEPT[[:token, agency]] ||= ana(agency).hand

  # Never the same twice, because the same application sent twice is one.
  def restaurant(**changes) = RESTAURANT.merge(effective_on: (Date.today + 30).iso8601, payroll: 200_000 + (KEPT[:count] = KEPT.fetch(:count, 0) + 1), **changes)
  def monolith = @monolith ||= Agents::Monolith.new(MONOLITH.to_s, id: "quoting-agent", secret: ENV.fetch("AGENT_SECRET"))
  def exchanged(scopes = Agents::Tools::SCOPES.values.flatten.uniq, from: token) = monolith.exchange(from, scopes)
  def v2(token, method, path, body = nil) = monolith.call(token, method, path, body)
  def claims(token) = JWT.decode(token, nil, false).first

  # What the monolith's own key could sign if there were a mistake in it.
  def forged(token, **changes) = JWT.encode(claims(token).merge(changes.transform_keys(&:to_s)), OpenSSL::PKey.read(ENV.fetch("TOKEN_SIGNING_KEY")), "ES256")

  def new_application(token = self.token, **changes) = server.tool(token, "create_application", answers: restaurant(**changes)).fetch("application_id")

  def quoted(token = self.token, application = new_application(token))
    server.tool(token, "ask_for_quotes", application_id: application)
    eventually { server.tool(token, "read_quotes", application_id: application)["quotes"].find { |quote| quote["carrier"] == "larkmoor" } }
  end

  def eventually(seconds = 40)
    finish = Process.clock_gettime(Process::CLOCK_MONOTONIC) + seconds
    until (found = yield)
      flunk "it did not happen in #{seconds} s" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > finish
      sleep 1 # each look is a call, and calls are counted
    end
    found
  end

  def audit(action, agency: "harbor") = rows(agency, "select payload from audit_entries order by seq").map { |row| JSON.parse(row["payload"]) }.select { |entry| entry["action"] == action }
  def policies(agency = "harbor") = rows(agency, "select id from policies").to_a

  def rows(agency, sql)
    KEPT[:owner] ||= PG.connect(host: ENV.fetch("DATABASE_HOST"), dbname: "underpin", user: "underpin_owner", password: ENV.fetch("OWNER_PASSWORD"))
    KEPT[:owner].transaction do |owner|
      owner.exec_params("select set_config('app.tenant', (select id::text from tenants where slug = $1), true)", [agency])
      owner.exec(sql)
    end
  end

  def problem(answer) = JSON.parse(answer.body)
end
