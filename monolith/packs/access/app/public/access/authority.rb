# frozen_string_literal: true

module Access
  # Three permissions that are easy to confuse. The state licenses a person for a line. The carrier appoints an
  # agency. And only a carrier that delegated it lets the agency bind; without that the agency asks and the carrier binds.
  module Authority
    class << self
      def licensed!(actor, state:, line:)
        found = License.where(user_id: actor.user_id, state: state.to_s, line: line.to_s).where(expires_on: today..).exists?
        return if found

        raise Refused.new(:forbidden, :license_missing, "You hold no license for #{line} in #{state}.")
      end

      def appointed?(carrier)
        in_force(Appointment.where(carrier: carrier.to_s)).exists?
      end

      def bind!(actor, carrier:, line:, state:, premium:)
        licensed!(actor, state:, line:)
        unless appointed?(carrier)
          raise Refused.new(:forbidden, :appointment_missing, "The agency is not appointed by #{carrier}.")
        end

        limit = in_force(BindingAuthority.where(carrier: carrier.to_s, line: line.to_s)).pick(:max_premium)
        raise Refused.new(:forbidden, :binding_authority_missing, "#{carrier} binds #{line} itself.") if limit.nil?
        raise Refused.new(:forbidden, :binding_authority_exceeded, "The premium is above the authority given by #{carrier}.") if premium > limit
      end

      private

      def in_force(scope) = scope.where("ends_on is null or ends_on >= ?", today)
      def today = Time.current.to_date
    end
  end
end
