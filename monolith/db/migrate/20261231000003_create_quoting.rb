# frozen_string_literal: true

require_relative "../../lib/wall/tenant_table"

class CreateQuoting < ActiveRecord::Migration[8.1]
  include Wall::TenantTable

  def change
    tenant_table :switches do |t|
      t.string :carrier, null: false
      t.string :state, null: false, default: "legacy"
      t.integer :version, null: false, default: 0
      t.string :rulebook
      t.string :evaluator_source
      t.timestamps
      t.index %i[tenant_id carrier], unique: true
      t.check_constraint "state in ('legacy', 'shadow', 'canary', 'service')", name: "switches_state"
    end

    # A decision is never rewritten. A new one takes its place and the old one says why.
    tenant_table :decisions do |t|
      t.bigint :application_id, null: false
      t.integer :application_version, null: false
      t.string :carrier, null: false
      t.string :outcome, null: false
      t.string :field
      t.string :reason, null: false
      t.string :rulebook, null: false
      t.jsonb :applicant, null: false
      t.date :effective_on, null: false
      t.datetime :quoted_at
      t.datetime :superseded_at
      t.string :superseded_by
      t.string :comparison, null: false, default: "none"
      t.datetime :claimed_at
      t.datetime :created_at, null: false
      t.index %i[tenant_id application_id application_version carrier], unique: true, where: "superseded_at is null",
              name: "index_decisions_current"
      t.index %i[tenant_id application_id]
      # A step back finds what is still open, and the job after it what was taken back. Neither passes over the years before.
      t.index %i[tenant_id carrier effective_on], where: "superseded_at is null and quoted_at is null", name: "index_decisions_open"
      t.index %i[tenant_id carrier effective_on], where: "superseded_by = 'step_back'", name: "index_decisions_stepped_back"
      t.index %i[tenant_id id], where: "comparison = 'waiting'", name: "index_decisions_to_compare"
      t.check_constraint "outcome in ('accept', 'refer', 'decline', 'not_offered', 'needs_answer')", name: "decisions_outcome"
      t.check_constraint "comparison in ('none', 'waiting', 'done')", name: "decisions_comparison"
    end
    tenant_reference :decisions, :applications, :application_id

    tenant_table :comparisons do |t|
      t.bigint :decision_id, null: false
      t.string :carrier, null: false
      t.string :rulebook, null: false
      t.string :evaluator_source, null: false
      t.string :result, null: false
      t.boolean :reason_differs, null: false, default: false
      t.jsonb :legacy, null: false
      t.jsonb :service
      t.string :failure
      t.integer :took_ms, null: false
      t.datetime :created_at, null: false
      t.datetime :counted_at
      t.index %i[tenant_id decision_id]
      t.index %i[tenant_id id], where: "counted_at is null", name: "index_comparisons_to_count"
      t.check_constraint "result in ('equal', 'different', 'failed')", name: "comparisons_result"
    end
    tenant_reference :comparisons, :decisions, :decision_id

    tenant_table :quote_requests do |t|
      t.bigint :application_id, null: false
      t.integer :application_version, null: false
      t.string :carrier, null: false
      t.string :reference, null: false
      t.bigint :cover_limit, null: false
      t.bigint :deductible, null: false
      t.string :status, null: false
      t.integer :attempts, null: false, default: 0
      t.timestamps
      t.index %i[tenant_id application_id application_version carrier cover_limit deductible], unique: true, name: "index_quote_requests_once"
      t.index %i[tenant_id updated_at], where: "status = 'waiting'", name: "index_quote_requests_waiting"
      t.check_constraint "status in ('new', 'waiting', 'quoted', 'withdrawn', 'timed_out')", name: "quote_requests_status"
    end
    tenant_reference :quote_requests, :applications, :application_id

    # A quote carries its own answer and rulebook, so nothing that happens to the switch can reach it.
    tenant_table :quotes do |t|
      t.bigint :quote_request_id, null: false
      t.bigint :application_id, null: false
      t.integer :application_version, null: false
      t.string :carrier, null: false
      t.string :line, null: false
      t.string :state, null: false
      t.string :status, null: false
      t.bigint :premium
      t.bigint :cover_limit, null: false
      t.bigint :deductible, null: false
      t.integer :version, null: false
      t.string :outcome, null: false
      t.string :reason, null: false
      t.string :rulebook, null: false
      t.date :effective_on, null: false
      t.datetime :expires_at, null: false
      t.timestamps
      t.index %i[tenant_id quote_request_id], unique: true
      t.index %i[tenant_id application_id]
      t.check_constraint "status in ('bindable', 'referred', 'bound')", name: "quotes_status"
      t.check_constraint "status = 'referred' or premium > 0", name: "quotes_premium"
    end
    tenant_reference :quotes, :quote_requests, :quote_request_id
    tenant_reference :quotes, :applications, :application_id

    # Counters per carrier, rulebook and evaluator over all tenants, because the bound is about the rules and a small agency
    # would never see enough requests. `requests` are the answered ones and `mismatches` the different answers among them; both only
    # grow. `answered_in_a_row` is how many were answered since `last_silence`, the comparison without an answer that has the
    # highest number. No tenant, no applicant: nothing here belongs to anybody.
    create_table :shadow_tallies do |t|
      t.string :carrier, null: false
      t.string :rulebook, null: false
      t.string :evaluator_source, null: false
      t.bigint :requests, null: false, default: 0
      t.bigint :mismatches, null: false, default: 0
      t.bigint :answered_in_a_row, null: false, default: 0
      t.bigint :last_silence, null: false, default: 0
      t.index %i[carrier rulebook evaluator_source], unique: true
      t.check_constraint "mismatches between 0 and requests and answered_in_a_row between 0 and requests", name: "shadow_tallies_counts"
    end
    reversible do |direction|
      direction.up do
        execute "grant select, insert, update on shadow_tallies to underpin_app"
        execute "grant usage on sequence shadow_tallies_id_seq to underpin_app"
      end
    end
  end
end
