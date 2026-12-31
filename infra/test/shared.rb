# frozen_string_literal: true

require "digest"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"
require "yaml"

# What every check needs: run a command, fail with its output, and fetch a tool only if its bytes are the expected ones.
module Shared
  INFRA = File.expand_path("..", __dir__)
  CACHE = File.join(INFRA, ".cache")

  Failed = Class.new(StandardError)

  HELM_VERSION = "4.3.3"
  HELM_SHA256 = {
    "darwin-arm64" => "f9159afca8952e25e7fd4f9b74b07cb402b11a6c38c5366f930cfd2ef27f5462",
    "darwin-amd64" => "5507653dc84c6df03802241446486777b421737ea15cf16f5bc59db8b31244fe",
    "linux-arm64" => "4df87b2eb63600185b960efb3eb16524e4cc50a0165555943639fae4ca462637",
    "linux-amd64" => "6cdf79e68da335e67f615c89c9ff090ff4733dbfef5ee8fd5f93ffbdd7460656"
  }.freeze

  module_function

  def run(*command, input: "", env: {}, chdir: INFRA)
    output, status = Open3.capture2e(env, *command, stdin_data: input, chdir: chdir)
    raise Failed, "#{command.join(" ")}\n#{output.lines.last(40).join}" unless status.success?

    output
  end

  def arm? = RbConfig::CONFIG["host_cpu"].match?(/arm64|aarch64/)

  def download(url, sha256)
    FileUtils.mkdir_p(CACHE)
    path = File.join(CACHE, "#{sha256[0, 12]}-#{File.basename(url)}")
    unless File.exist?(path) && Digest::SHA256.file(path).hexdigest == sha256
      part = "#{path}.#{Process.pid}"
      run("curl", "--fail", "--silent", "--show-error", "--location", "--output", part, url)
      actual = Digest::SHA256.file(part).hexdigest
      raise Failed, "#{url} has SHA-256 #{actual}, expected #{sha256}" unless actual == sha256

      File.rename(part, path)
    end
    path
  end

  def helm
    @helm ||= begin
      platform = "#{RbConfig::CONFIG["host_os"].match?(/darwin/) ? "darwin" : "linux"}-#{arm? ? "arm64" : "amd64"}"
      archive = download("https://get.helm.sh/helm-v#{HELM_VERSION}-#{platform}.tar.gz", HELM_SHA256.fetch(platform))
      folder = File.join(CACHE, "helm-#{HELM_VERSION}-#{platform}")
      FileUtils.mkdir_p(folder)
      run("tar", "-xzf", archive, "-C", folder, "--strip-components", "1")
      File.join(folder, "helm")
    end
  end
end
