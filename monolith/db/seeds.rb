# frozen_string_literal: true

# Two agencies to try things with, and how to sign in to them, printed once. AGENT_SECRET is what agents/ was started with. Run by the owner of the tables:
#   DATABASE_USER=underpin_owner DATABASE_PASSWORD=... bin/rails db:seed
%w[harbor summit].each do |slug|
  next if Access::Agencies.id_of(slug)

  puts JSON.generate(Access::Agencies.open(slug, states: Appetite::Fields::STATES, lines: Appetite::Fields::LINES, carriers: Appetite::Fields::CARRIERS, max_premium: 50_000,
                                                  agent_secret: ENV["AGENT_SECRET"].presence))
end
