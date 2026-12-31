# frozen_string_literal: true

# bin/rails switch:status[harbor]   switch:forward[harbor,larkmoor,legacy]   switch:back[harbor,larkmoor,shadow]
namespace :switch do
  def operator(slug)
    tenant_id = Access::Agencies.id_of(slug) || abort("no such agency")
    Access::Actor.new(tenant_id:, user_id: nil, agent: "operator:#{ENV.fetch("OPERATOR", "console")}", session_id: nil, scopes: [])
  end

  def show(status) = puts(JSON.generate(status.to_h))

  task :status, [:agency] => :environment do |_, args|
    Quoting::Engines.carriers.each_key { |carrier| show(Quoting::Switch.status(operator(args[:agency]).tenant_id, carrier)) }
  end

  task :rulebook, %i[agency carrier from to] => :environment do |_, args|
    show(Quoting::Switch.change_rulebook!(operator(args[:agency]), args[:carrier], from: args[:from], to: args[:to]))
  rescue Access::Refused => e
    abort("#{e.code}: #{e.message}")
  end

  { forward: :forward!, back: :back! }.each do |name, step|
    task name, %i[agency carrier from] => :environment do |_, args|
      show(Quoting::Switch.public_send(step, operator(args[:agency]), args[:carrier], from: args[:from]))
    rescue Access::Refused => e
      abort("#{e.code}: #{e.message}")
    end
  end
end
