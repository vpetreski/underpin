# frozen_string_literal: true

module Access
  # Base of every table in the main database. A new row belongs to the tenant whose transaction it is written in.
  class Record < ActiveRecord::Base
    primary_abstract_class

    before_create { self.tenant_id ||= Tenancy.current! if has_attribute?(:tenant_id) }
  end
end
