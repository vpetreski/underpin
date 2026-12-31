# frozen_string_literal: true

# Any number of these can stand beside each other: a call needs nothing from the one before it.
port ENV.fetch("PORT", 7580)
threads 1, 8
environment "production"
# After SIGTERM, calls that are running get this long to finish.
force_shutdown_after 20
