# frozen_string_literal: true

require "test_helper"

class HealthTest < ActionDispatch::IntegrationTest
  test "alive and ready" do
    %w[/healthz /readyz /up].each do |path|
      get path
      assert_equal [200, { "status" => "ok" }], [response.status, response.parsed_body], path
    end
  end

  # Otherwise a short break of the database would restart every process at once.
  test "without the database it is alive and not ready" do
    Access::Record.define_singleton_method(:with_connection) { |**| raise ActiveRecord::ConnectionNotEstablished }
    get "/healthz"
    assert_response :ok
    get "/readyz"
    assert_response :service_unavailable
  ensure
    Access::Record.singleton_class.remove_method(:with_connection)
  end
end
