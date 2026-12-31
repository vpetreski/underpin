# frozen_string_literal: true

require_relative "shared"

# Installs the chart on a throwaway cluster and does to it what happens to a live platform, with requests running all the
# time. A step passes on what was counted, not on what a command said.
class KindDrill
  CLUSTER = "underpin-test"
  IMAGE = "docker.io/underpin-test/standin"
  NODE = "kindest/node:v1.37.0@sha256:a1ed56cfb0e7b93589bdf97c8cd566405a265939e3620fc4f5de89adff580ae5"
  NAMESPACE = "underpin"
  OUTSIDE = { "database" => "database", "user" => "sleep", "stranger" => "sleep" }.freeze

  attr_reader :steps

  def initialize
    @steps = {}
    @folder = Dir.mktmpdir("underpin-kind-")
    @env = { "KUBECONFIG" => File.join(@folder, "kubeconfig") }
  end

  def call
    self.class.clean
    prepare
    %i[install hardened network_policies upgrade broken_migration appetite_killed appetite_hangs appetite_gone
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
    cluster = Thread.new do
      Shared.run("kind", "create", "cluster", "--name", CLUSTER, "--image", NODE, "--wait", "180s",
                 "--config", File.join(__dir__, "cluster.yaml"), env: @env)
    end
    archives = %w[v1 v2].to_h { |version| [version, build(version)] }
    cluster.join
    nodes = Shared.run("kind", "get", "nodes", "--name", CLUSTER).split
    @digests = archives.transform_values { |archive| nodes.map { |node| import(node, archive) }.uniq.first }
    surroundings
  end

  def build(version)
    archive = File.join(@folder, "#{version}.tar")
    Shared.run("docker", "build", "--quiet", "--label", "underpin-test=1", "--build-arg", "VERSION=#{version}", "--tag", "#{IMAGE}:#{version}", Shared::STANDIN)
    Shared.run("docker", "save", "--output", archive, "#{IMAGE}:#{version}")
    archive
  end

  # Puts the image on a node under its digest, as a registry would, and returns the digest.
  def import(node, archive)
    Shared.run("docker", "cp", archive, "#{node}:/image.tar")
    before = digests_on(node)
    Shared.run("docker", "exec", node, "ctr", "--namespace", "k8s.io", "images", "import", "--digests", "--base-name", IMAGE, "/image.tar")
    (digests_on(node) - before).first || raise(Shared::Failed, "#{node} has no new image")
  end

  def digests_on(node)
    Shared.run("docker", "exec", node, "ctr", "--namespace", "k8s.io", "images", "list", "--quiet").scan(/^#{Regexp.escape(IMAGE)}@(sha256:\h{64})$/).flatten
  end

  def surroundings
    kubectl("apply", "--filename", File.join(__dir__, "outside.yaml"))
    OUTSIDE.each do |name, mode|
      pod = {
        apiVersion: "v1", kind: "Pod", metadata: { name: name, namespace: "outside", labels: { role: name } },
        # On the control plane, so that draining a worker never takes away the one who counts.
        spec: { nodeName: "#{CLUSTER}-control-plane", tolerations: [{ operator: "Exists" }], terminationGracePeriodSeconds: 0,
                containers: [{ name: "main", image: "#{IMAGE}@#{@digests["v1"]}", command: ["python", "/app/app.py", mode] }] }
      }
      kubectl("apply", "--filename", "-", input: pod.to_json)
    end
    kubectl("wait", "--for=condition=Ready", "pod", "--all", "--namespace", "outside", "--timeout", "120s")
    kubectl("create", "namespace", NAMESPACE)
    # The cluster itself refuses any pod that is not fully restricted.
    kubectl("label", "namespace", NAMESPACE, "pod-security.kubernetes.io/enforce=restricted")
    %w[web jobs migrate].each { |name| kubectl("create", "secret", "generic", "underpin-#{name}", "--from-literal=PGUSER=nobody", namespace: true) }
  end

  # --- the steps

  def install
    release("install", "v1")
    counted = under_load { sleep 5 }
    expect_all_answered(counted)
    expect(counted["route"].keys == ["service"], "the appetite pods did not answer: #{counted["route"]}")
    counted
  end

  def hardened
    %w[web jobs appetite].each do |name|
      pod = pods(name).first
      expect(inside(pod, "id", "-u").strip != "0", "#{name} runs as root")
      expect(refused { inside(pod, "touch", "/app/x") }, "#{name} can write to its file system")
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

  def upgrade
    counted = under_load { release("upgrade", "v2") }
    expect_all_answered(counted)
    expect(counted["version"].keys.sort == %w[v1 v2], "the load did not see both versions: #{counted["version"]}")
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
    expect(counted["route"]["legacy"].to_i.positive?, "no request met the hanging pod: the fault did not happen")
    after = under_load { sleep 5 }
    expect(after["route"].keys == ["service"], "the hanging pod still gets requests after 15 s: #{after["route"]}")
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
    expect(counted["route"]["legacy"].to_i.positive?, "no request was answered by the legacy code: the fault did not happen")
    counted
  end

  def evictions_and_drain
    counted = under_load do
      first, second = pods("web")
      evict(first)
      expect(refused { evict(second) }, "both web pods could be evicted at once")
      settle { pods("web").size == 2 }
      ready
      node = "#{CLUSTER}-worker"
      kubectl("drain", node, "--ignore-daemonsets", "--delete-emptydir-data", "--timeout", "180s")
      ready
      kubectl("uncordon", node)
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
    last = under_load { sleep 2 }
    expect(last["version"].keys == ["v1"], "version 1 is not back: #{last["version"]}")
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
    settle { pods.empty? }
    kinds = "deployments,replicasets,pods,jobs,services,serviceaccounts,secrets,configmaps,networkpolicies,poddisruptionbudgets"
    left = kubectl("get", kinds, "--output", "name", namespace: true).split
    expected = %w[serviceaccount/default configmap/kube-root-ca.crt secret/underpin-web secret/underpin-jobs secret/underpin-migrate]
    expect((left - expected).empty?, "left behind: #{(left - expected).join(", ")}")
    {}
  end

  # --- the tools

  def kubectl(*arguments, input: "", namespace: false)
    Shared.run("kubectl", *arguments, *(namespace ? ["--namespace", NAMESPACE] : []), input: input, env: @env)
  end

  def helm(*arguments) = Shared.run(Shared.helm, *arguments, "--namespace", NAMESPACE, env: @env)

  def release(action, version, *flags)
    values = {
      images: %w[monolith appetite].to_h { |name| [name, { repository: IMAGE, digest: @digests.fetch(version) }] },
      database: { host: "database.outside.svc.cluster.local", peers: [outside("database")] },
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

  # Requests run from before the block until after it.
  def under_load
    command = ["kubectl", "exec", "--stdin", "user", "--namespace", "outside", "--", "python", "/app/app.py", "load", "web.#{NAMESPACE}.svc.cluster.local"]
    Open3.popen3(@env, *command) do |input, output, error, process|
      sleep 2
      begin
        yield
        sleep 1
      ensure
        input.close
      end
      counted = output.read
      expect(process.value.success?, "the load stopped: #{error.read}")
      return JSON.parse(counted)
    end
  end

  def expect_all_answered(counted)
    expect(counted["requests"].positive? && counted["failed"].zero?, "#{counted["failed"]} of #{counted["requests"]} requests failed: #{counted["errors"]}")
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

  def inside(pod, *command) = kubectl("exec", pod, "--", *command, namespace: true)

  def refused
    yield
    false
  rescue Shared::Failed
    true
  end

  def connects?(namespace, pod, host, port)
    script = "import socket; socket.create_connection(('#{host}', #{port}), timeout=2)"
    kubectl("exec", pod, "--namespace", namespace, "--", "python", "-c", script)
    true
  rescue Shared::Failed => error
    raise unless error.message.match?(/TimeoutError|ConnectionRefusedError|timed out/)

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
