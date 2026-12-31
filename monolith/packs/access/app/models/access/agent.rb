# frozen_string_literal: true

module Access
  # A program that may act for a person who named it. Its secret is random, so a plain hash is enough.
  class Agent < Record
    def self.authenticated(client_id, secret)
      agent = find_by(client_id: client_id.to_s, active: true)
      agent if agent && ActiveSupport::SecurityUtils.secure_compare(agent.secret_digest, digest(secret))
    end

    def self.digest(secret) = Digest::SHA256.hexdigest(secret.to_s)
  end
end
