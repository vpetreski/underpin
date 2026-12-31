# frozen_string_literal: true

require "stringio"
require_relative "lib/appetite/service"

$stdout.sync = true

module Appetite
  # The same service behind an AWS Lambda function URL or an HTTP API (payload format 2.0).
  module Lambda
    SERVICE = Service.load

    def self.call(event:, context:)
      http = event.dig("requestContext", "http") || {}
      body = event["body"].to_s
      body = body.unpack1("m") if event["isBase64Encoded"]
      status, headers, parts = SERVICE.call(
        "REQUEST_METHOD" => http["method"], "PATH_INFO" => event["rawPath"], "rack.input" => StringIO.new(body),
        "HTTP_X_REQUEST_ID" => event.dig("headers", "x-request-id") || context&.aws_request_id
      )
      { statusCode: status, headers: headers, body: parts.join, isBase64Encoded: false }
    end
  end
end
