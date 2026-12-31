# frozen_string_literal: true

require "minitest/autorun"
require "stringio"
# The service takes its log when it is loaded.
stdout, $stdout = $stdout, StringIO.new
require_relative "../lambda"
$stdout = stdout

# The event format of a function URL and of an HTTP API, payload version 2.0.
class LambdaTest < Minitest::Test
  def event(method, path, body = nil, **more)
    { "version" => "2.0", "rawPath" => path, "headers" => {}, "requestContext" => { "http" => { "method" => method, "path" => path } },
      "body" => body, "isBase64Encoded" => false, **more }
  end

  def call(event) = Appetite::Lambda.call(event: event, context: nil)

  def test_the_same_paths_and_answers
    assert_equal 200, call(event("GET", "/healthz"))[:statusCode]
    assert_equal 405, call(event("GET", "/v1/decisions"))[:statusCode]
    answer = call(event("POST", "/v1/decisions", '{"rulebook":"x","facts":{}}'))
    assert_equal [409, "unknown_rulebook"], [answer[:statusCode], JSON.parse(answer[:body])["code"]]
  end

  def test_a_body_in_base64
    body = ['{"rulebook":"x"}'].pack("m0")

    assert_equal 409, call(event("POST", "/v1/decisions", body, "isBase64Encoded" => true))[:statusCode]
    assert_equal 400, call(event("POST", "/v1/decisions", body))[:statusCode]
  end

  def test_an_event_that_is_not_http
    assert_equal 404, call({ "n" => 3 })[:statusCode]
  end
end
