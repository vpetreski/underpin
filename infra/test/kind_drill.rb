# frozen_string_literal: true

require "securerandom"
require "openssl"
require_relative "shared"
require_relative "../../monolith/test/support/filter_pattern"

# Installs the chart with the real images on a throwaway cluster and does to it what happens to a live platform, with people
# working all the time. A step passes on what was counted, not on what a command said.
class KindDrill
  CLUSTER = "underpin-test"
  IMAGES = "docker.io/underpin-test"
  ROOT = File.expand_path("..", Shared::INFRA)
  # name => folder that is the build context, Dockerfile
  BUILDS = { "monolith" => [ROOT, "monolith/Dockerfile"], "appetite" => ["#{ROOT}/appetite", "appetite/Dockerfile"] }.freeze
  POSTGRES = "postgres:18.7-trixie@sha256:6ffe8a1f493d046f17c6ba72238347d9b9c63bf90d1dd385ecee394942eaf8bc"
  NODE = "kindest/node:v1.37.0@sha256:a1ed56cfb0e7b93589bdf97c8cd566405a265939e3620fc4f5de89adff580ae5"
  NAMESPACE = "underpin"
  WORKER = "#{CLUSTER}-worker"
  CONTROL_PLANE = "#{CLUSTER}-control-plane"

  attr_reader :steps

  def initialize
    @steps = {}
    @folder = Dir.mktmpdir("underpin-kind-")
    @passwords = %w[master owner app].to_h { |role| [role, SecureRandom.hex(16)] }
    @env = { "KUBECONFIG" => File.join(@folder, "kubeconfig") }
  end

  def call
    self.class.clean
    prepare
    %i[install hardened network_policies move_the_switch alarms_can_hear upgrade broken_migration appetite_killed appetite_hangs appetite_gone
       evictions_and_drain rollback outage_is_seen uninstall].each { |name| step(name) }
    steps
  ensure
    self.class.clean
    FileUtils.remove_entry(@folder)
  end

  # Removes only what carries this test's name.
  def self.clean
    Shared.run("kind", "delete", "cluster", "--name", CLUSTER)
    images = Shared.run("docker", "images", "--quiet", "--filter", "label=underpin-test").split.uniq
    Shared.run("docker", "rmi", "--force", *images) if images.any?
  end

  private

  def step(name)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    facts = begin
      { pass: true }.merge(send(name))
    rescue Shared::Failed => error
      { pass: false, error: error.message }
    end
    facts[:seconds] = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).round(1)
    steps[name] = facts
    warn "#{facts[:pass] ? "pass" : "FAIL"} #{name} #{facts.except(:pass).to_json}"
    raise Shared::Failed, "install failed, nothing after it can be judged" if name == :install && !facts[:pass]
  end

  def expect(holds, message) = holds || raise(Shared::Failed, message)

  # --- the place

  def prepare
    builds = BUILDS.keys.product(%w[v1 v2]).to_h { |name, version| [[name, version], Thread.new { build(name, version) }] }
    Shared.run("kind", "create", "cluster", "--name", CLUSTER, "--image", NODE, "--wait", "180s", "--config", File.join(__dir__, "cluster.yaml"), env: @env)
    builds.each_value(&:join)
    # The two versions differ in a label only: what is tested is the change, and the certificates hold for both.
    @digests = builds.keys.to_h { |name, version| [[name, version], import(name, version)] }
    surroundings
  end

  def build(name, version)
    folder, dockerfile = BUILDS.fetch(name)
    Shared.run("docker", "build", "--quiet", "--provenance=false", "--label", "underpin-test=#{version}", "--tag", "#{IMAGES}/#{name}:#{version}",
               "--file", File.join(ROOT, dockerfile), folder)
  end

  # Puts the image on the nodes under its digest, as a registry would, and returns the digest.
  def import(name, version)
    image = "#{IMAGES}/#{name}"
    nodes = [WORKER, "#{WORKER}2", *(CONTROL_PLANE if name == "appetite")]
    nodes.map do |node|
      Thread.new do
        before = digests_on(node, image)
        load_into(node, "#{image}:#{version}", "--digests", "--base-name", image)
        (digests_on(node, image) - before).first || raise(Shared::Failed, "#{node} has no new image")
      end
    end.map(&:value).uniq.first
  end

  def load_into(node, image, *flags)
    platform = "linux/#{Shared.arm? ? "arm64" : "amd64"}"
    statuses = Open3.pipeline(["docker", "save", "--platform", platform, image],
                              ["docker", "exec", "--interactive", node, "ctr", "--namespace", "k8s.io", "images", "import", *flags, "-", { out: File::NULL, err: File::NULL }])
    expect(statuses.all?(&:success?), "#{image} could not be copied to #{node}")
  end

  def digests_on(node, image)
    Shared.run("docker", "exec", node, "ctr", "--namespace", "k8s.io", "images", "list", "--quiet").scan(/^#{Regexp.escape(image)}@(sha256:\h{64})$/).flatten
  end

  def reference(name, version) = "#{IMAGES}/#{name}@#{@digests.fetch([name, version])}"

  def surroundings
    kubectl("apply", "--filename", File.join(__dir__, "outside.yaml"))
    pod("database", image: POSTGRES, env: [{ name: "POSTGRES_PASSWORD", value: @passwords["master"] }],
                    readinessProbe: { exec: { command: %w[pg_isready -h 127.0.0.1 -U postgres] }, periodSeconds: 1 })
    %w[user stranger].each { |name| pod(name, image: reference("appetite", "v1"), command: %w[sleep infinity]) }
    kubectl("wait", "--for=condition=Ready", "pod", "--all", "--namespace", "outside", "--timeout", "180s")
    # A pod may become ready before PostgreSQL has started for the second and last time.
    outside_exec("database", "sh", "-c", "until pg_isready -q -h $(hostname -i) -U postgres; do sleep 0.2; done")
    outside_exec("database", "psql", "-U", "postgres", "-v", "ON_ERROR_STOP=1", "-v", "owner_password=#{@passwords["owner"]}",
                 "-v", "app_password=#{@passwords["app"]}", input: File.read(File.join(ROOT, "monolith/db/roles.sql")))
    outside_exec("user", "tee", "/tmp/load.rb", input: File.read(File.join(__dir__, "load.rb")))

    kubectl("create", "namespace", NAMESPACE)
    # The cluster itself refuses any pod that is not fully restricted.
    kubectl("label", "namespace", NAMESPACE, "pod-security.kubernetes.io/enforce=restricted")
    app = { DATABASE_USER: "underpin_app", DATABASE_PASSWORD: @passwords["app"], SECRET_KEY_BASE: SecureRandom.hex(64) }
    secret("jobs", app)
    secret("web", app.merge(TOKEN_SIGNING_KEY: OpenSSL::PKey::EC.generate("prime256v1").to_pem))
    secret("migrate", app.merge(owner))
  end

  def owner = { DATABASE_USER: "underpin_owner", DATABASE_PASSWORD: @passwords["owner"] }

  # On the control plane, so that draining a worker never takes away the one who counts.
  def pod(name, **container)
    manifest = {
      apiVersion: "v1", kind: "Pod", metadata: { name: name, namespace: "outside", labels: { role: name } },
      spec: { nodeName: CONTROL_PLANE, tolerations: [{ operator: "Exists" }], terminationGracePeriodSeconds: 0, containers: [{ name: "main", **container }] }
    }
    kubectl("apply", "--filename", "-", input: manifest.to_json)
  end

  def secret(name, values)
    manifest = { apiVersion: "v1", kind: "Secret", metadata: { name: "underpin-#{name}", namespace: NAMESPACE }, stringData: values }
    kubectl("apply", "--filename", "-", input: manifest.to_json)
  end

  # --- the steps

  def install
    release("install", "v1")
    seeds = rails("db:seed", owner)
    @person = JSON.parse(seeds.lines.find { |line| line.include?('"harbor"') } || raise(Shared::Failed, "no seeds: #{seeds}"))
    counted = under_load { sleep 5 }
    expect_all_answered(counted)
    counted
  end

  def hardened
    %w[web jobs appetite].each do |name|
      pod = pods(name).first
      expect(inside(pod, "id", "-u").strip != "0", "#{name} runs as root")
      expect(refused { inside(pod, "touch", "./x") }, "#{name} can write to its file system")
      inside(pod, "touch", "/tmp/x")
      expect(refused { inside(pod, "ls", "/var/run/secrets/kubernetes.io/serviceaccount/token") }, "#{name} has a Kubernetes token")
    end
    {}
  end

  def network_policies
    from = { "stranger" => ["outside", "stranger"], "user" => ["outside", "user"] }
    %w[web jobs appetite].each { |name| from[name] = [NAMESPACE, pods(name).first] }
    # By address, so that a refused DNS question cannot pass for a refused connection.
    address = %w[web appetite].to_h { |name| [name, kubectl("get", "service", name, "--output", "jsonpath={.spec.clusterIP}", namespace: true)] }
    address["database"] = kubectl("get", "service", "database", "--namespace", "outside", "--output", "jsonpath={.spec.clusterIP}")
    ports = { "web" => 80, "appetite" => 80, "database" => 5432 }
    allowed = [%w[user web], %w[web appetite], %w[jobs appetite], %w[web database], %w[jobs database], %w[stranger database]]
    denied = [%w[stranger web], %w[stranger appetite], %w[user appetite], %w[appetite database], %w[appetite web], %w[jobs web]]
    wrong = (allowed + denied).reject do |source, target|
      connects?(*from.fetch(source), address.fetch(target), ports.fetch(target)) == allowed.include?([source, target])
    end
    expect(wrong.empty?, "wrong way round: #{wrong.map { |pair| pair.join(" -> ") }.join(", ")}")
    { allowed: allowed.size, denied: denied.size }
  end

  # The real commands, with the proof inside the image. Only the evidence from traffic is planted, because collecting it
  # takes thousands of requests. From here on the appetite service answers for one carrier, inside the person's request.
  def move_the_switch
    expect(switch("legacy") == "shadow", "legacy -> shadow")
    sql(<<~SQL)
      insert into shadow_tallies (carrier, rulebook, evaluator_source, requests, answered_in_a_row)
      select carrier, rulebook, evaluator_source, 10000, 10000 from switches where carrier = 'dunmarrow'
      on conflict (carrier, rulebook, evaluator_source) do update set requests = excluded.requests, answered_in_a_row = excluded.answered_in_a_row
    SQL
    expect(switch("shadow") == "canary", "shadow -> canary")
    expect(switch("canary") == "service", "canary -> service")
    counted = under_load { sleep 5 }
    expect_all_answered(counted)
    expect(counted["service"].positive? && counted["legacy"].zero?, "the service did not answer: #{counted}")
    counted
  end

  # What the containers really wrote, against the patterns of the alarms.
  def alarms_can_hear
    alarms = FilterPattern.of(File.join(Shared::INFRA, "terraform/modules/alarms/main.tf"))
    heard = []
    settle do
      heard = %w[web jobs].flat_map { |name| events(name) }
      heard.count { |event| event["event"] == "switch.moved" } >= 3 && heard.any? { |event| event.values_at("event", "position") == %w[switch.position service] }
    end
    rang = alarms.transform_values { |pattern| heard.count { |event| pattern.match?(JSON.generate(event)) } }
    expect(heard.any? { |event| event["event"] == "appetite.compared" }, "web wrote no comparison")
    expect(rang.delete("switch-silent").positive?, "the alarm for silence hears nothing")
    expect(rang.values.all?(&:zero?), "an alarm rings although all is well: #{rang}")
    { lines: heard.map { |event| event["event"] }.tally }
  end

  def upgrade
    counted = under_load { release("upgrade", "v2") }
    expect_all_answered(counted)
    expect_version("v2")
    counted
  end

  def broken_migration
    before = pods("web").sort
    counted = under_load do
      expect(refused { release("upgrade", "v1", "--set-json", 'migrate.command=["false"]') }, "a release with a failed migration went through")
    end
    expect_all_answered(counted)
    expect(pods("web").sort == before, "the failed migration replaced pods")
    # The stopped job stays, so that somebody can read its log. The next good release takes it away.
    kubectl("get", "job", "migrate", namespace: true)
    release("upgrade", "v2")
    expect(refused { kubectl("get", "job", "migrate", namespace: true) }, "the failed migration is still there after a good release")
    counted
  end

  def appetite_killed
    counted = under_load do
      signal(pods("appetite").first, "KILL")
      sleep 5
    end
    ready
    expect_all_answered(counted)
    expect(restarts("appetite").positive?, "no appetite container was restarted: the kill did not happen")
    counted
  end

  def appetite_hangs
    victim = pods("appetite").first
    counted = under_load do
      signal(victim, "STOP")
      sleep 15
    end
    expect_all_answered(counted)
    expect(counted["legacy"].positive?, "no request met the hanging pod: the fault did not happen")
    after = under_load { sleep 5 }
    expect(after["legacy"].zero? && after["service"].positive?, "the hanging pod still gets requests after 15 s: #{after}")
    kubectl("delete", "pod", victim, "--force", "--grace-period=0", namespace: true)
    ready
    counted
  end

  def appetite_gone
    counted = under_load do
      kubectl("scale", "deployment/appetite", "--replicas=0", namespace: true)
      settle { pods("appetite").empty? }
      sleep 5
      expect(pods("web").size == 2 && kubectl("get", "deployment/web", "--output", "jsonpath={.status.readyReplicas}", namespace: true) == "2",
             "the monolith is not ready without the appetite service")
    end
    kubectl("scale", "deployment/appetite", "--replicas=2", namespace: true)
    ready
    expect_all_answered(counted)
    expect(counted["legacy"].positive?, "no request was answered by the legacy code: the fault did not happen")
    counted
  end

  def evictions_and_drain
    counted = under_load do
      first, second = pods("web")
      evict(first)
      expect(refused { evict(second) }, "both web pods could be evicted at once")
      settle { pods("web").size == 2 }
      ready
      kubectl("drain", WORKER, "--ignore-daemonsets", "--delete-emptydir-data", "--timeout", "180s")
      ready
      kubectl("uncordon", WORKER)
    end
    expect_all_answered(counted)
    counted
  end

  def rollback
    counted = under_load do
      # Revision 1 is the first install.
      helm("rollback", "underpin", "1", "--wait", "--timeout", "180s")
      settle { pods.size == 6 }
    end
    expect_all_answered(counted)
    expect_version("v1")
    counted
  end

  # The other steps count zero. This one shows that the counter can count.
  def outage_is_seen
    counted = under_load do
      kubectl("delete", "pod", "--selector", "app.kubernetes.io/name=web", "--force", "--grace-period=0", namespace: true)
      ready
    end
    expect(counted["failed"].positive?, "every web pod was gone and no request failed")
    counted
  end

  def uninstall
    helm("uninstall", "underpin", "--wait", "--timeout", "120s")
    # All of them, also one that has ended and is not yet cleared away.
    settle { kubectl("get", "pods", "--output", "name", namespace: true).empty? }
    kinds = "deployments,replicasets,pods,jobs,services,serviceaccounts,secrets,configmaps,networkpolicies,poddisruptionbudgets"
    left = kubectl("get", kinds, "--output", "name", namespace: true).split
    expected = %w[serviceaccount/default configmap/kube-root-ca.crt secret/underpin-web secret/underpin-jobs secret/underpin-migrate]
    expect((left - expected).empty?, "left behind: #{(left - expected).join(", ")}")
    {}
  end

  # --- the tools

  def kubectl(*arguments, input: "", namespace: false)
    Shared.run("kubectl", *(namespace ? ["--namespace", NAMESPACE] : []), *arguments, input: input, env: @env)
  end

  def helm(*arguments) = Shared.run(Shared.helm, *arguments, "--namespace", NAMESPACE, env: @env)

  def release(action, version, *flags)
    values = {
      images: BUILDS.keys.to_h { |name| [name, { repository: "#{IMAGES}/#{name}", digest: @digests.fetch([name, version]) }] },
      database: { host: "database.outside.svc.cluster.local", sslMode: "disable", peers: [outside("database")] },
      web: { allowFrom: [outside("user")] }
    }
    file = File.join(@folder, "values.json")
    File.write(file, values.to_json)
    helm(action, "underpin", File.join(Shared::INFRA, "chart"), "--values", file, "--wait", "--timeout", "180s", *flags)
    settle { pods.size == 6 }
  end

  def outside(role)
    { namespaceSelector: { matchLabels: { "kubernetes.io/metadata.name": "outside" } }, podSelector: { matchLabels: { role: role } } }
  end

  # People work from before the block until after it. Besides what they saw, it tells who answered for the moved carrier: the
  # service, or the legacy code because the service did not.
  def under_load
    before = answers
    command = ["kubectl", "exec", "--stdin", "user", "--namespace", "outside", "--", "ruby", "/tmp/load.rb", "http://web.#{NAMESPACE}.svc.cluster.local",
               "harbor", *@person.values_at("email", "password")]
    counted = Open3.popen3(@env, *command) do |input, output, error, process|
      output.gets || raise(Shared::Failed, "the load did not start: #{error.read}")
      begin
        yield
        sleep 1
      ensure
        input.close
      end
      result = output.read
      expect(process.value.success?, "the load stopped: #{error.read}")
      JSON.parse(result)
    end
    after = answers
    counted.merge("service" => after["equal"] - before["equal"], "legacy" => after["failed"] - before["failed"], "different" => after["different"] - before["different"])
  end

  def answers
    Hash.new(0).merge(sql("select result, count(*) from comparisons group by result").lines.to_h { |line| line.strip.split("|").then { |result, count| [result, count.to_i] } })
  end

  def sql(statement) = outside_exec("database", "psql", "-U", "postgres", "-d", "underpin", "-At", "-v", "ON_ERROR_STOP=1", "-c", statement).strip

  def rails(task, env = {})
    inside(pods("web").first, "env", *env.map { |name, value| "#{name}=#{value}" }, "bin/rails", task)
  end

  # The person who may move the switch is a person of her own where the seeds make one, otherwise the one who signs in.
  def switch(from)
    operator = (@person["operator"] || @person).then { |person| { OPERATOR: person["email"], OPERATOR_PASSWORD: person["password"] } }
    JSON.parse(rails("switch:forward[harbor,dunmarrow,#{from}]", operator).lines.last).fetch("state")
  end

  # The lines for the alarms, among everything else that these containers wrote.
  def events(name)
    kubectl("logs", "--selector", "app.kubernetes.io/name=#{name}", "--tail", "-1", namespace: true).lines.grep(/\A\{"event":/).map { |line| JSON.parse(line) }
  end

  def expect_all_answered(counted)
    expect(counted["requests"].positive? && counted["failed"].zero?, "#{counted["failed"]} of #{counted["requests"]} requests failed: #{counted["errors"]}")
    expect(counted["different"].zero?, "#{counted["different"]} answers differ from the legacy code")
  end

  def expect_version(version)
    images = kubectl("get", "pods", "--output", "jsonpath={.items[*].spec.containers[0].image}", namespace: true).split.uniq.sort
    expect(images == BUILDS.keys.map { |name| reference(name, version) }.sort, "not only #{version} runs: #{images}")
  end

  def pods(name = nil)
    selector = name ? ["--selector", "app.kubernetes.io/name=#{name}"] : []
    kubectl("get", "pods", *selector, "--field-selector", "status.phase!=Failed", "--output", "jsonpath={.items[*].metadata.name}", namespace: true).split
  end

  def ready
    %w[web jobs appetite].each { |name| kubectl("rollout", "status", "deployment/#{name}", "--timeout", "120s", namespace: true) }
  end

  def restarts(name)
    kubectl("get", "pods", "--selector", "app.kubernetes.io/name=#{name}", "--output", "jsonpath={.items[*].status.containerStatuses[0].restartCount}", namespace: true).split.sum(&:to_i)
  end

  def settle(seconds: 90)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + seconds
    until yield
      expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline, "not settled after #{seconds} s: #{pods.join(" ")}")
      sleep 1
    end
  end

  def outside_exec(pod, *command, input: "") = kubectl("exec", "--stdin", pod, "--namespace", "outside", "--", *command, input: input)

  def inside(pod, *command) = kubectl("exec", pod, "--", *command, namespace: true)

  def refused
    yield
    false
  rescue Shared::Failed
    true
  end

  def connects?(namespace, pod, host, port)
    script = "Socket.tcp('#{host}', #{port}, connect_timeout: 2).close"
    kubectl("exec", pod, "--namespace", namespace, "--", "ruby", "-rsocket", "-e", script)
    true
  rescue Shared::Failed => error
    raise unless error.message.match?(/ETIMEDOUT|ECONNREFUSED|timed out/)

    false
  end

  # From the node, because a container cannot send these signals to its own first process.
  def signal(pod, name)
    node, id = kubectl("get", "pod", pod, "--output", "jsonpath={.spec.nodeName} {.status.containerStatuses[0].containerID}", namespace: true).split
    process = Shared.run("docker", "exec", node, "crictl", "inspect", "--output", "go-template", "--template", "{{.info.pid}}", id.delete_prefix("containerd://")).strip
    Shared.run("docker", "exec", node, "kill", "-#{name}", process)
  end

  def evict(pod)
    body = { apiVersion: "policy/v1", kind: "Eviction", metadata: { name: pod, namespace: NAMESPACE } }
    kubectl("create", "--raw", "/api/v1/namespaces/#{NAMESPACE}/pods/#{pod}/eviction", "--filename", "-", input: body.to_json)
  end
end
