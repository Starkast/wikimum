# frozen_string_literal: true

require "stringio"

require_relative "../test_helper"
require_relative "../../lib/services/authorized_user"
require_relative "../../lib/services/github_login"
require_relative "../../lib/services/logfmt_logger"

class GithubLoginTest < Minitest::Test
  CODE = "fake_code"
  SECRET = "fake_secret"
  TOKEN = "fake_token"

  def identify
    @log = StringIO.new
    ClimateControl.modify(GITHUB_BASIC_CLIENT_ID: "fake_id", GITHUB_BASIC_SECRET_ID: SECRET) do
      GithubLogin.new(log: LogfmtLogger.new(@log)).identify(CODE)
    end
  end

  def stub_token
    stub_request(:post, GithubLogin::ACCESS_TOKEN_URL)
      .with(body: { client_id: "fake_id", client_secret: SECRET, code: CODE }, headers: { "Accept" => "application/json" })
  end

  def stub_user
    stub_request(:get, "https://api.github.com/user").with(headers: { "Authorization" => "Bearer #{TOKEN}" })
  end

  def stub_member
    stub_request(:get, "https://api.github.com/orgs/starkast/members/octocat")
  end

  def assert_nothing_secret(reply)
    [CODE, SECRET, TOKEN].each do |secret|
      refute_includes reply.to_s, secret
      refute_includes @log.string, secret
    end
  end

  def test_member
    stub_token.to_return_json(body: { access_token: TOKEN })
    stub_user.to_return_json(body: { id: 42, login: "octocat", email: "octocat@example.com" })
    stub_member.to_return(status: 204)

    reply = identify

    assert_equal({ user: { id: 42, login: "octocat", email: "octocat@example.com" }, starkast: true }, reply)
    assert_match(/at=info class=GithubLogin method=identify login=octocat starkast=true/, @log.string)
    assert_nothing_secret(reply)
  end

  def test_not_a_member
    stub_token.to_return_json(body: { access_token: TOKEN })
    stub_user.to_return_json(body: { id: 42, login: "octocat" })
    stub_member.to_return(status: 302)

    assert_same false, identify[:starkast]
  end

  def test_refused_code
    stub_token.to_return_json(body: { error: "bad_verification_code", error_description: "Expired" })

    reply = identify

    assert_equal({ error: "GitHub refused: bad_verification_code" }, reply)
    assert_match(/at=warn .*bad_verification_code/, @log.string)
    assert_nothing_secret(reply)
  end

  def test_failures_say_nothing_about_the_response
    failures = [
      -> { stub_token.to_return(status: 500, body: "#{SECRET} #{TOKEN}") },
      -> { stub_token.to_return(body: "not JSON #{TOKEN}") },
      -> { stub_token.to_return_json(body: { unexpected: TOKEN }) },
      -> { stub_token.to_timeout },
      lambda do
        stub_token.to_return_json(body: { access_token: TOKEN })
        stub_user.to_return(status: 401, headers: { "X-Echo" => TOKEN }, body: TOKEN)
      end,
    ]

    failures.each do |failure|
      WebMock.reset!
      failure.call
      reply = identify

      assert_equal({ error: "Can't ask GitHub" }, reply)
      assert_match(/at=error class=GithubLogin method=identify error=/, @log.string)
      assert_nothing_secret(reply)
    end
  end
end
