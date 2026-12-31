# frozen_string_literal: true

require_relative "../../lib/wall/tenant_table"

class CreatePolicies < ActiveRecord::Migration[8.1]
  include Wall::TenantTable

  def change
    # Binding and issuing are two events at two times. One application becomes at most one policy, whatever was quoted.
    tenant_table :policies do |t|
      t.bigint :application_id, null: false
      t.bigint :quote_id, null: false
      t.bigint :bound_by, null: false
      t.string :carrier, null: false
      t.bigint :premium, null: false
      t.bigint :cover_limit, null: false
      t.bigint :deductible, null: false
      t.date :effective_on, null: false
      t.string :status, null: false, default: "bound"
      t.string :binder_number, null: false
      t.string :policy_number
      t.datetime :bound_at, null: false
      t.datetime :issued_at
      t.timestamps
      t.index %i[tenant_id application_id], unique: true
      t.index %i[tenant_id quote_id], unique: true
      t.index %i[tenant_id updated_at], where: "status = 'bound'", name: "index_policies_not_issued"
      t.check_constraint "status = 'bound' or (status = 'issued' and policy_number is not null)", name: "policies_status"
    end
    tenant_reference :policies, :applications, :application_id
    tenant_reference :policies, :quotes, :quote_id
    tenant_reference :policies, :users, :bound_by
  end
end
