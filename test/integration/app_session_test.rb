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

  def assert_logged_in
    get "/user"

    assert_equal 200, last_response.status
  end

  def assert_logged_out
    get "/user"

    assert_equal 302, last_response.status
    assert_match(/^wikimum_session=;/, last_response["Set-Cookie"].to_s, "the browser should drop the cookie")
  end

  def test_sessions_end_after_their_lifetime
    env "rack.session", session_for(@user, authenticated_at: Time.now - User::SESSION_LIFETIME + 60)
    assert_logged_in

    env "rack.session", session_for(@user, authenticated_at: Time.now - User::SESSION_LIFETIME - 60)
    assert_logged_out
  end

  def test_sessions_end_with_their_user
    env "rack.session", session_for(User.new(login: "gone") { |user| user.id = 0 })

    assert_logged_out
  end

  def test_logging_out_ends_the_sessions_on_other_devices
    here = session_for(@user)
    there = session_for(@user)
    env "rack.session", here
    header "X-CSRF-Token", Rack::Protection::AuthenticityToken.token(here)
    post "/authorize/reset"
    assert_equal 302, last_response.status

    [here, there].each do |session|
      env "rack.session", session
      assert_logged_out
    end

    env "rack.session", session_for(@user)
    assert_logged_in
  end

  def test_a_copy_of_the_cookie_does_not_work_after_logging_out
    get "/authorize/dev"
    cookie = rack_mock_session.cookie_jar["wikimum_session"]
    assert_logged_in

    get "/user"
    post "/authorize/reset", authenticity_token: last_response.body[/authenticity_token['"][^>]*?value=['"]([^'"]+)/, 1]
    assert_nil rack_mock_session.cookie_jar["wikimum_session"].then { |value| value unless value.to_s.empty? }

    set_cookie "wikimum_session=#{Rack::Utils.escape(cookie)}"
    assert_logged_out
    get "/authorize/dev"
    assert_logged_in
  ensure
    User.where(github_id: 1337).delete
  end

  def test_logging_in_works_with_an_ended_session
    env "rack.session", session_for(@user, authenticated_at: Time.at(0))
    header "Referer", "http://example.org/"
    ClimateControl.modify(GITHUB_BASIC_CLIENT_ID: "id") { get "/authorize" }

    assert_equal 302, last_response.status
    refute_nil last_request.session[:state]
    assert_nil last_request.session[:user_id]
    assert_match(/^wikimum_session=[^;]/, last_response["Set-Cookie"].to_s)
  end

  def test_sessions_end_when_login_finds_the_user_is_no_longer_a_member
    @user.update(github_id: 4711)
    session = session_for(@user)
    App.login_client = Object.new.tap { |client| def client.identify(_code) = [{ id: 4711, login: "test" }, false] }
    env "rack.session", session.merge(state: "ours")

    get "/authorize/callback?code=x&state=ours"

    assert_equal 403, last_response.status
    env "rack.session", session
    assert_logged_out
  ensure
    App.login_client = nil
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
    env "rack.session", session_for(@user)

    get "https://example.org/"

    cookie = Array(last_response["Set-Cookie"]).join("\n")
    assert_match(/^wikimum_session=/, cookie)
    %w[secure httponly samesite=lax].each { |flag| assert_match(/; #{flag}/i, cookie) }
  end
end
