# frozen_string_literal: true

class HealthController < ActionController::API
  # Whether the process answers. It says nothing about the database: a restart does not repair that.
  def live = render(json: { status: "ok" })

  # Whether requests should come here.
  def show
    Access::Record.with_connection { |connection| connection.select_value("select 1") }
    render json: { status: "ok" }
  rescue ActiveRecord::ActiveRecordError
    render json: { status: "no database" }, status: :service_unavailable
  end
end
