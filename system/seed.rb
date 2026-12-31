# frozen_string_literal: true

# The people of the two agencies that monolith/db/seeds.rb opens, and of a third one for `break`: one JSON line for each,
# with the password, said once. Runs as the owner of the tables.
# Ana sells and is licensed. Omar moves the switch. Rosa reads whose answers change and approves it.
ROLES = { "omar" => "operator", "rosa" => "rules_approver" }.freeze

opened = begin
  real, $stdout = $stdout, StringIO.new
  load Rails.root.join("db/seeds.rb")
  $stdout.string.lines.map { |line| JSON.parse(line) }
ensure
  $stdout = real
end
unless Access::Agencies.id_of("visitor")
  opened << Access::Agencies.open("visitor", states: %w[NY], lines: %w[bop], carriers: Appetite::Fields::CARRIERS, max_premium: 50_000).deep_stringify_keys
end

opened.each do |facts|
  agency = facts.fetch("agency")
  puts JSON.generate(facts.except(*ROLES.values))
  Access::Tenancy.within(Access::Agencies.id_of(agency)) do
    ROLES.each do |name, role|
      # Whoever came with the agency already has a password.
      person = facts[role] || { "email" => "#{name}@#{agency}.example", "password" => SecureRandom.base58(16) }.tap { |one| Access::User.create!(name: name.capitalize, **one) }
      puts JSON.generate({ agency:, **person, role: })
    end
  end
end
