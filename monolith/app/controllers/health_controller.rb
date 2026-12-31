# frozen_string_literal: true

class HealthController < ActionController::API
  def show
    Access::Record.with_connection { |connection| connection.select_value("select 1") }
    render json: { status: "ok" }
  rescue ActiveRecord::ActiveRecordError
    render json: { status: "no database" }, status: :service_unavailable
  end
end
