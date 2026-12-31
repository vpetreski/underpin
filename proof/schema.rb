# frozen_string_literal: true

require_relative "../prover/lib/underpin/prover"
require_relative "../monolith/packs/appetite/app/public/appetite/fields"

module Proof
  # Every applicant the proof speaks about: the declared domain of the facts, without a list of its own.
  # `valid` says which combinations exist. A missing value contradicts nothing.
  SCHEMA = Underpin::Schema.define do
    Appetite::Fields::DOMAIN.each do |name, values|
      missing = Appetite::Fields::OPTIONAL.key?(name)
      case values
      when Range then integer name, values, missing: missing
      when Appetite::Fields::BOOLEAN then boolean name, missing: missing
      else enum name, values, missing: missing
      end
    end
    valid do |f|
      f.quoted_on <= f.effective_on &&
        (f.years_owned.nil? || f.years_in_business.nil? || f.years_owned <= f.years_in_business) &&
        (f.systems_age.nil? || f.building_age.nil? || f.systems_age <= f.building_age)
    end
  end
end
