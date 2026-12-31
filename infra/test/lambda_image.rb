# frozen_string_literal: true

require_relative "shared"

# One image, two homes. The same body must get the same answer over HTTP and as a Lambda event, with the start command that
# Terraform gives the function. The emulator covers the event and the response, not IAM and not real start times.
module LambdaImage
  BODY = { rulebook: "0" * 64, facts: { state: "CA" } }.to_json

  module_function

  def command
    text = File.read(File.join(Shared::INFRA, "terraform/variables.tf"))
    JSON.parse(text[/variable "appetite_lambda_command" \{.*?default\s*=\s*(\[.*?\])/m, 1])
  end

  def check(image = nil, body_file = nil)
    body = body_file ? File.read(body_file) : BODY
    built = Shared.run("docker", "build", "--quiet", "--label", "underpin-test=1", Shared::STANDIN).strip unless image
    image ||= built
    entrypoint = JSON.parse(Shared.run("docker", "image", "inspect", image)).dig(0, "Config", "Entrypoint")
    raise Shared::Failed, "the image has the entrypoint #{entrypoint}; Lambda would pass its command to it" if entrypoint&.any?

    http = answer(image, [], 8080, "/v1/decisions", body)
    event = answer(image, ["--volume", "#{Shared.emulator}:/emulator:ro", "--entrypoint", "/emulator"], 8080,
                   "/2015-03-31/functions/function/invocations", body, command)
    raise Shared::Failed, "over HTTP #{http}, on Lambda #{event}" unless http == event && http["outcome"]

    { stand_in: !built.nil?, start_command: command }
  ensure
    Shared.run("docker", "rmi", "--force", built) if built
  end

  # Starts the image as locked down as the chart does, asks once, and removes it.
  def answer(image, flags, port, path, body, start = [])
    id = Shared.run("docker", "run", "--detach", "--rm", "--read-only", "--tmpfs", "/tmp", "--user", "1000", "--cap-drop", "ALL",
                    "--publish", "127.0.0.1::#{port}", *flags, image, *start).strip
    address = URI("http://#{Shared.run("docker", "port", id, "#{port}/tcp").lines.first.strip}#{path}")
    attempts = 0
    begin
      JSON.parse(Net::HTTP.post(address, body, "Content-Type" => "application/json").body)
    rescue SystemCallError, EOFError => error
      raise Shared::Failed, "#{image} does not answer: #{error.message}\n#{Shared.run("docker", "logs", id)}" if (attempts += 1) > 60

      sleep 0.25
      retry
    end
  ensure
    Open3.capture2e("docker", "rm", "--force", id) if id
  end
end
