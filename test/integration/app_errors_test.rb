# frozen_string_literal: true

require "stringio"

require_relative "../test_helper"
require_relative "../integration_test_helper"

class AppErrorsTest < Minitest::Test
  include Rack::Test::Methods

  def app
    STATIC_APP
  end

  # Like in production, the test environment raises them instead
  def setup
    [BaseController, ApiController].each { |controller| controller.set :raise_errors, false }
    @original_log = App.log
    @output = StringIO.new
    App.log = LogfmtLogger.new(@output)
  end

  def teardown
    [BaseController, ApiController].each { |controller| controller.set :raise_errors, true }
    App.log = @original_log
    App.login_client = nil
  end

  def test_errors_are_logged_once
    App.login_client = Object.new.tap { |client| def client.identify(_code) = raise(LoginClient::Error, "Can't ask GitHub") }
    env "rack.session", { state: "ours", login: "octocat" }

    get "/authorize/callback?code=secret&state=ours"

    assert_equal 500, last_response.status
    assert_match(/\Aat=error class=ErrorLog error=LoginClient::Error location=\S+:\d+ message="Can't ask GitHub" request=GET path=\S+ user=octocat /, @output.string)
    assert_equal 1, @output.string.lines.size
    refute_includes @output.string, "secret"
    assert_empty last_request.env["rack.errors"].string
  end

  def test_what_visitors_get_wrong_is_not_logged
    ["/missing-page", "/%00", "/.api/pages/1", "/authorize/callback?code=x&state=y", "/list?a#{'[b]' * 200}=1"].each do |path|
      get path

      assert_operator last_response.status, :<, 500, path
    end
    assert_empty @output.string
  end
end
