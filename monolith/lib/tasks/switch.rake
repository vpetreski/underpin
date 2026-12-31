# frozen_string_literal: true

require "io/console"

# bin/rails switch:status[harbor]   switch:forward[harbor,larkmoor,legacy]   switch:back[harbor,larkmoor,shadow]
# The switch moves for a person with the role `operator`: OPERATOR is the address, the password is asked for or is in OPERATOR_PASSWORD.
namespace :switch do
  def as_operator(agency)
    password = ENV["OPERATOR_PASSWORD"] || ($stdin.tty? ? $stdin.getpass("Password: ") : abort("OPERATOR_PASSWORD is missing"))
    operator, = Access::Sessions.sign_in(agency:, email: ENV["OPERATOR"], password:)
    abort("sign_in_refused: Agency, address or password is wrong.") unless operator
    show(yield(operator))
  rescue Access::Refused => e
    abort("#{e.code}: #{e.message}")
  rescue ActiveRecord::LockWaitTimeout, ActiveRecord::QueryCanceled
    abort("try_again: The database took too long, or somebody else holds the switch. Nothing was moved. Try again.")
  ensure
    Access::Sessions.sign_out(operator) if operator
  end

  def show(status) = puts(JSON.generate(status.to_h))

  task :status, [:agency] => :environment do |_, args|
    tenant_id = Access::Agencies.id_of(args[:agency]) || abort("no such agency")
    Quoting::Engines.carriers.each_key { |carrier| show(Quoting::Switch.status(tenant_id, carrier)) }
  end

  task :rulebook, %i[agency carrier from to] => :environment do |_, args|
    as_operator(args[:agency]) { |operator| Quoting::Switch.change_rulebook!(operator, args[:carrier], from: args[:from], to: args[:to]) }
  end

  { forward: :forward!, back: :back! }.each do |name, step|
    task name, %i[agency carrier from] => :environment do |_, args|
      as_operator(args[:agency]) { |operator| Quoting::Switch.public_send(step, operator, args[:carrier], from: args[:from]) }
    end
  end
end
