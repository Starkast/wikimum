# frozen_string_literal: true

require "base64"
require "openssl"

require_relative "../test_helper"
require_relative "../integration_test_helper"

class AppSessionTest < Minitest::Test
  include Rack::Test::Methods

  attr_reader :app

  def setup
    @app = STATIC_APP
    @user = User.create(email: "test@test", login: "test")
  end

  def teardown
    @user.destroy
  end

  # What rack-session wrote before version 2, and still reads if it gets to
  def test_the_old_cookie_format_is_not_accepted
    session = { "session_id" => "a" * 64, "login" => @user.login, "user_id" => @user.id, "starkast" => true }
    data = Base64.strict_encode64(Marshal.dump(session))
    set_cookie "wikimum_session=#{data}--#{OpenSSL::HMAC.hexdigest("SHA1", ENV.fetch("SESSION_SECRET"), data)}"

    get "/user"

    assert_equal 302, last_response.status
  end

  def test_cookie_is_only_sent_over_https
    @app = ClimateControl.modify(REDIRECT_TO_HTTPS: "1") { DYNAMIC_APP.call }
    env "rack.session", { login: @user.login, user_id: @user.id, starkast: true }

    get "https://example.org/"

    cookie = Array(last_response["Set-Cookie"]).join("\n")
    assert_match(/^wikimum_session=/, cookie)
    %w[secure httponly samesite=lax].each { |flag| assert_match(/; #{flag}/i, cookie) }
  end
end
