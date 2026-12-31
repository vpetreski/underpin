# frozen_string_literal: true

# Who may move the switch and who may approve changed rules. The application reads that and cannot write it, so no mistake
# in it can make somebody an operator.
class AddRoles < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :roles, :string, array: true, null: false, default: []
    add_check_constraint :users, "roles <@ array['operator', 'rules_approver']::varchar[]", name: "users_roles"
    reversible do |direction|
      direction.up { execute "revoke insert, update on users from underpin_app" }
      direction.down { execute "grant insert, update on users to underpin_app" }
    end
  end
end
