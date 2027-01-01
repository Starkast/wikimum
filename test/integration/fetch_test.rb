# frozen_string_literal: true

require "json"
require "rbconfig"
require "tmpdir"
require "wait_for_it"

require_relative "../test_helper"
require_relative "../integration_test_helper"

class FetchTest < Minitest::Test
  include Rack::Test::Methods

  def app
    STATIC_APP
  end

  def setup
    @dir = Dir.mktmpdir
    @socket = File.join(@dir, "fetch.sock")
    @original_fetcher = App.link_title_fetcher
    App.link_title_fetcher = LinkTitleClient.new(@socket)
    @user = User.create(email: "test@test", login: "test")
    session = { login: @user.login, user_id: @user.id, starkast: true }
    env "rack.session", session
    header "X-CSRF-Token", Rack::Protection::AuthenticityToken.token(session)
  end

  def teardown
    App.link_title_fetcher = @original_fetcher
    @user.destroy
    FileUtils.remove_entry(@dir)
  end

  def with_fetch
    WaitForIt.new("#{RbConfig.ruby} bin/fetch", env: { FETCH_SOCKET: @socket }, timeout: 10, wait_for: /method=run/) do |spawn|
      yield spawn
    end
  end

  def test_invalid_urls
    with_fetch do
      %w[http://127.0.0.1/ http://localhost:8080 http://192.168.1.1 https://wikimum.invalid/].each do |url|
        post "/link-title", url: url

        assert_equal 200, last_response.status
        assert_equal({ "url" => url, "error" => "Invalid URL" }, JSON.parse(last_response.body))
      end
    end
  end

  def test_the_wiki_works_without_the_daemon
    post "/link-title", url: "https://example.com/"

    assert_equal 200, last_response.status
    assert_equal "Can't fetch titles right now", JSON.parse(last_response.body)["error"]
  end
end
