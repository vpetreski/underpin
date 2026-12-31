# frozen_string_literal: true

# bin/rails audit:verify   audit:verify[harbor]
# One line for each agency. Ends with 1 if a chain is broken or an entry has waited for its seal for more than a minute. `seq` and
# `digest` are the head of the chain: kept somewhere else, they show later whether its end was cut off.
namespace :audit do
  task :verify, [:agency] => :environment do |_, args|
    only = args[:agency] && (Access::Agencies.id_of(args[:agency]) || abort("no such agency"))
    whole = true
    verify = lambda do |tenant|
      report = Access::Tenancy.within(tenant) { Access::Audit.verify }
      whole &&= report.intact && report.oldest_unsealed.to_f < 60
      puts JSON.generate({ tenant:, **report.to_h })
    end
    only ? verify.(only) : Access::Tenancy.each_tenant_id(&verify)
    exit 1 unless whole
  end
end
