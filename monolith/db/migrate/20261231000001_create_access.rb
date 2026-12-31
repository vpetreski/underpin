# frozen_string_literal: true

require_relative "../../lib/wall/tenant_table"

class CreateAccess < ActiveRecord::Migration[8.1]
  include Wall::TenantTable

  def change
    # The one table without a wall: a sign-in has to find its agency before there is a tenant. Names only.
    create_table :tenants do |t|
      t.string :slug, null: false, index: { unique: true }
      t.string :name, null: false
      t.timestamps
    end
    reversible { |direction| direction.up { execute "grant select on tenants to underpin_app" } }

    tenant_table :users do |t|
      t.string :email, null: false
      t.string :name, null: false
      t.string :password_digest, null: false
      t.timestamps
      t.index %i[tenant_id email], unique: true
    end

    tenant_table :sessions, grants: %w[select insert update delete] do |t|
      t.bigint :user_id, null: false
      t.string :token_digest, null: false
      t.datetime :expires_at, null: false
      t.datetime :revoked_at
      t.timestamps
      t.index %i[tenant_id token_digest], unique: true
    end
    tenant_reference :sessions, :users, :user_id

    tenant_table :agents do |t|
      t.string :client_id, null: false
      t.string :name, null: false
      t.string :secret_digest, null: false
      t.string :scopes, array: true, null: false, default: []
      t.boolean :active, null: false, default: true
      t.timestamps
      t.index %i[tenant_id client_id], unique: true
    end

    # A license is per person, state and line. An appointment and a binding authority are given to the agency.
    tenant_table :licenses do |t|
      t.bigint :user_id, null: false
      t.string :state, null: false
      t.string :line, null: false
      t.string :number, null: false
      t.date :expires_on, null: false
      t.timestamps
      t.index %i[tenant_id user_id state line], unique: true
    end
    tenant_reference :licenses, :users, :user_id

    tenant_table :appointments do |t|
      t.string :carrier, null: false
      t.date :ends_on
      t.timestamps
      t.index %i[tenant_id carrier], unique: true
    end

    tenant_table :binding_authorities do |t|
      t.string :carrier, null: false
      t.string :line, null: false
      t.bigint :max_premium, null: false
      t.date :ends_on
      t.timestamps
      t.index %i[tenant_id carrier line], unique: true
    end

    # Append only: the application may neither change nor delete an entry.
    tenant_table :audit_entries, grants: %w[select insert] do |t|
      t.text :payload, null: false
      # To find an approval among everything else. The database works it out from the text that was hashed; nobody writes it.
      # A column, because behind the wall PostgreSQL looks up only a plain comparison in an index. An expression on the text
      # would be worked out for every entry of the agency.
      t.virtual :action, type: :text, as: "payload::jsonb ->> 'action'", stored: true
      t.index %i[tenant_id action id]
    end

    # The place of each entry in the chain, given afterwards by one job. Append only as well.
    tenant_table :audit_seals, grants: %w[select insert] do |t|
      t.bigint :seq, null: false
      t.bigint :entry_id, null: false
      t.string :previous, null: false
      t.string :digest, null: false
      t.index %i[tenant_id seq], unique: true
      t.index %i[tenant_id entry_id], unique: true
    end
    tenant_reference :audit_seals, :audit_entries, :entry_id

    # What the job still has to seal, so that it need not go through the whole audit every second. Only a list of work: the
    # check of the audit does not believe it.
    tenant_table :unsealed_entries, grants: %w[select insert delete] do |t|
      t.bigint :entry_id, null: false
      t.index %i[tenant_id entry_id], unique: true
    end
    tenant_reference :unsealed_entries, :audit_entries, :entry_id

    tenant_table :outbox_events, grants: %w[select insert update delete] do |t|
      t.string :topic, null: false
      t.jsonb :payload, null: false
      t.datetime :created_at, null: false
      t.datetime :published_at
      t.index %i[tenant_id id], where: "published_at is null", name: "index_outbox_events_waiting"
    end

    tenant_table :idempotency_keys, grants: %w[select insert update delete] do |t|
      t.bigint :user_id, null: false
      t.string :key, null: false
      t.string :fingerprint, null: false
      t.integer :status
      t.text :body
      t.datetime :created_at, null: false
      t.index %i[tenant_id user_id key], unique: true
    end
    tenant_reference :idempotency_keys, :users, :user_id
  end
end
