# frozen_string_literal: true

module Wall
  # Creates a table that belongs to one tenant per row and puts the wall around it in the same step, so that no
  # table can be added and the wall forgotten. The owner is behind the wall too (FORCE).
  module TenantTable
    APP_ROLE = "underpin_app"
    TENANT = "nullif(current_setting('app.tenant', true), '')::bigint"

    def tenant_table(name, grants: %w[select insert update])
      create_table(name) do |t|
        t.references :tenant, null: false, foreign_key: true, index: false
        yield t
        t.index %i[tenant_id id], unique: true
      end
      reversible do |direction|
        direction.up do
          execute "alter table #{name} enable row level security"
          execute "alter table #{name} force row level security"
          execute "create policy tenant_wall on #{name} using (tenant_id = #{TENANT}) with check (tenant_id = #{TENANT})"
          execute "grant #{grants.join(", ")} on #{name} to #{APP_ROLE}"
          execute "grant usage on sequence #{name}_id_seq to #{APP_ROLE}"
        end
      end
    end

    # Foreign keys are checked behind the wall by PostgreSQL itself, so the tenant is part of every one of them.
    def tenant_reference(from, to, column)
      add_foreign_key from, to, column: [:tenant_id, column], primary_key: %i[tenant_id id]
    end
  end
end
