# frozen_string_literal: true

# One process with a few threads. Kubernetes adds pods, not workers.
port ENV.fetch("PORT", 8080)
threads 4, 4
environment "production"
# After SIGTERM, requests that are running get this long to finish.
force_shutdown_after 20
