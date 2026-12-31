# frozen_string_literal: true

require_relative "shared"

# Reads the chart as Kubernetes would get it and returns every broken rule as one line, `LABEL: what`.
module ChartRules
  VALUES = File.join(Shared::INFRA, "chart/ci/eks.yaml")

  module_function

  def render(chart, *flags)
    Shared.run(Shared.helm, "template", "underpin", chart, "--kube-version", "1.37.0", "--values", VALUES, *flags)
  end

  def broken(chart)
    documents = [[], ["--set", "appetiteUrl=https://mock.lambda-url.us-east-1.on.aws"]].flat_map do |flags|
      YAML.load_stream(render(chart, *flags)).compact
    end
    (documents.flat_map { |document| check(document, documents) } + whole(documents) + refusals(chart)).uniq
  end

  def check(document, documents)
    case document["kind"]
    when "Deployment" then pod(document) + deployment(document, documents)
    when "Job" then pod(document) + job(document, documents)
    when "NetworkPolicy" then policy(document)
    when "Secret" then ["SECRETS: the chart itself holds a secret"]
    else []
    end
  end

  def pod(owner)
    name = owner.dig("metadata", "name")
    spec = owner.dig("spec", "template", "spec")
    pod_level = spec["securityContext"] || {}
    rules = {
      "SECURITY: #{name} may run as root" => pod_level["runAsNonRoot"] == true && pod_level["runAsUser"].to_i.positive?,
      "SECURITY: #{name} has no seccomp profile" => pod_level.dig("seccompProfile", "type") == "RuntimeDefault",
      "SECURITY: #{name} carries a token for the Kubernetes API" => spec["automountServiceAccountToken"] == false,
      "SECURITY: #{name} shares the default service account" => spec["serviceAccountName"] == name
    }
    spec["containers"].each do |container|
      context = container["securityContext"] || {}
      limits = container.dig("resources", "limits") || {}
      rules.merge!(
        "SECURITY: #{name} can write to its own file system" => context["readOnlyRootFilesystem"] == true,
        "SECURITY: #{name} can gain privileges" => context["allowPrivilegeEscalation"] == false && context.dig("capabilities", "drop") == ["ALL"],
        "LIMITS: #{name} has no limit on CPU or memory" => limits["cpu"] && limits["memory"] && container.dig("resources", "requests", "memory"),
        "IMAGE: #{name} is not pinned by digest" => container["image"].match?(/@sha256:\h{64}\z/)
      )
    end
    failures(rules)
  end

  def deployment(document, documents)
    name = document.dig("metadata", "name")
    spec = document["spec"]
    container = spec.dig("template", "spec", "containers", 0)
    labels = spec.dig("template", "metadata", "labels")
    budget = documents.find { |other| other["kind"] == "PodDisruptionBudget" && other.dig("spec", "selector", "matchLabels") == labels }
    pause = container.dig("lifecycle", "preStop", "sleep", "seconds").to_i
    failures(
      "ROLLING: #{name} loses a pod before the new one is ready" => spec.dig("strategy", "rollingUpdate", "maxUnavailable") == 0,
      "ROLLING: #{name} has one pod only" => spec["replicas"] >= 2,
      "ROLLING: #{name} stops before the cluster knows" => !container["ports"] || (pause >= 5 && spec.dig("template", "spec", "terminationGracePeriodSeconds") >= pause + 30),
      "PROBES: #{name} is never asked whether it lives" => container["ports"] ? container["livenessProbe"] && container["startupProbe"] : spec["minReadySeconds"].to_i >= 10,
      "PROBES: #{name} gets requests before it is ready" => !container["ports"] || container.dig("readinessProbe", "httpGet", "path") == "/readyz",
      "DISRUPTION: #{name} can lose all its pods at once" => budget && budget.dig("spec", "maxUnavailable") == 1,
      "NETWORK: #{name} has no policy of its own" => own_policy?(labels, documents)
    )
  end

  def job(document, documents)
    name = document.dig("metadata", "name")
    failures(
      "MIGRATION: it does not run before the pods change" => document.dig("metadata", "annotations", "helm.sh/hook") == "pre-install,pre-upgrade",
      "MIGRATION: a failed one is tried again on a half-changed schema" => document.dig("spec", "backoffLimit") == 0,
      "NETWORK: #{name} has no policy of its own" => own_policy?(document.dig("spec", "template", "metadata", "labels"), documents)
    )
  end

  def policy(document)
    name = document.dig("metadata", "name")
    ingress = document.dig("spec", "ingress") || []
    egress = document.dig("spec", "egress") || []
    failures(
      "NETWORK: #{name} accepts connections from anywhere" => ingress.all? { |rule| rule["from"]&.any? && rule["ports"]&.any? },
      "NETWORK: #{name} may connect to anything" => egress.all? { |rule| rule["to"]&.any? && rule["ports"]&.any? },
      "NETWORK: the appetite service may start connections" => name != "appetite" || egress.empty?
    )
  end

  def whole(documents)
    deny = documents.any? do |document|
      document["kind"] == "NetworkPolicy" && document["spec"] == { "podSelector" => {}, "policyTypes" => %w[Ingress Egress] }
    end
    failures("NETWORK: what no policy names is allowed" => deny)
  end

  def refusals(chart)
    %w[latest sha256:abc].filter_map do |digest|
      render(chart, "--set", "images.appetite.digest=#{digest}")
      "IMAGE: the chart accepts #{digest} as a digest"
    rescue Shared::Failed
      nil
    end
  end

  def own_policy?(labels, documents)
    documents.any? { |other| other["kind"] == "NetworkPolicy" && other.dig("spec", "podSelector", "matchLabels") == labels }
  end

  def failures(rules) = rules.reject { |_, holds| holds }.keys
end
