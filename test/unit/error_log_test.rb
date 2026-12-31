# frozen_string_literal: true

require "stringio"

require_relative "../test_helper"
require_relative "../../lib/app"
require_relative "../../lib/services/error_log"

class ErrorLogTest < Minitest::Test
  ENVIRONMENT = {
    "REQUEST_METHOD" => "GET", "PATH_INFO" => "/authorize/callback", "QUERY_STRING" => "code=secret",
    "rack.session" => { login: "octocat" }
  }.freeze

  BACKTRACE = [
    "<internal:array>:42:in 'Array#each'",
    "/bundle/gems/sequel/lib/sequel.rb:7:in 'fetch'",
    "#{ErrorLog::ROOT}/vendor/bundle/gems/haml/lib/haml.rb:3:in 'render'",
    "views/page/show.haml:12:in 'block'",
    "#{ErrorLog::ROOT}/lib/controllers/page_controller.rb:99:in 'show'",
    "#{ErrorLog::ROOT}/lib/services/error_log.rb:46:in 'call'",
  ].freeze

  def setup
    @original_log = App.log
    @output = StringIO.new
    App.log = LogfmtLogger.new(@output)
  end

  def teardown
    App.log = @original_log
  end

  def error(message = "Went wrong", backtrace: BACKTRACE)
    ArgumentError.new(message).tap { _1.set_backtrace(backtrace) }
  end

  def call(status, error)
    ErrorLog.new(->(env) { env["sinatra.error"] = error and [status, {}, []] }).call(ENVIRONMENT.dup)
  end

  def test_failed_requests
    assert_equal 500, call(500, error).first

    assert_equal 1, @output.string.lines.size
    assert_equal(
      'at=error class=ErrorLog error=ArgumentError location=views/page/show.haml:12 message="Went wrong" ' \
      'request=GET path=/authorize/callback user=octocat ' \
      "backtrace=\"views/page/show.haml:12 lib/controllers/page_controller.rb:99\"\n",
      @output.string
    )
  end

  def test_mistakes_by_the_visitor_are_not_errors
    call(400, error)

    assert_empty @output.string
  end

  def test_lines_are_short_enough_for_logger
    long = "å\n" * 5000
    backtrace = Array.new(50) { "#{ErrorLog::ROOT}/lib/#{'x' * 60}.rb:1:in 'x'" }
    ErrorLog.write(error(long, backtrace:), "REQUEST_METHOD" => long, "PATH_INFO" => long, "rack.session" => { login: long })

    assert_operator @output.string.bytesize, :<, 1024
    assert_match(/ user="[^"]+" backtrace="[^"]+"\n\z/, @output.string)
  end

  def test_errors_outside_the_app
    call(500, error(backtrace: BACKTRACE.first(2).reverse))

    assert_match(%r{location=/bundle/gems/sequel/lib/sequel.rb:7 }, @output.string)
  end

  def test_errors_without_a_request_or_backtrace
    ErrorLog.write(RuntimeError.new("Early"), nil)

    assert_match(/error=RuntimeError location="" message=Early request="" path="" user=""/, @output.string)
  end

  def test_a_broken_session_does_not_hide_the_error
    session = Class.new { def [](_key) = raise("No session") }.new
    ErrorLog.write(error, ENVIRONMENT.merge("rack.session" => session))

    assert_match(/error=ArgumentError .* user=""/, @output.string)
  end
end
