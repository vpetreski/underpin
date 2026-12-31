# frozen_string_literal: true

require_relative "../../lib/wall/tenant_table"

class CreateIntake < ActiveRecord::Migration[8.1]
  include Wall::TenantTable

  def change
    # There is no way to delete an application: the law asks for the declined and the abandoned ones too.
    tenant_table :applications do |t|
      t.string :business_name, null: false
      t.string :line, null: false
      t.string :state, null: false
      t.string :class_code, null: false
      t.string :kind, null: false
      t.date :effective_on, null: false
      %i[revenue payroll loss_total_3y].each { |money| t.bigint money }
      %i[employees power_units owner_trade_years loss_count_3y year_built coast_feet online_pct liquor_pct].each { |count| t.integer count }
      %i[founded_on owned_since systems_updated_on].each { |day| t.date day }
      %i[building_cover sprinklered has_prior_wc].each { |answer| t.boolean answer }
      t.integer :version, null: false, default: 1
      t.datetime :closed_at
      t.timestamps
    end
  end
end
