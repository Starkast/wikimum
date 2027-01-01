# frozen_string_literal: true

require "cgi/escape"
require "securerandom"

require_relative "../test_helper"
require_relative "../integration_test_helper"

class AppNotLoggedInTest < Minitest::Test
  include Rack::Test::Methods

  def app
    STATIC_APP
  end

  def setup
    @page_title = "Test åäö"
    @user = User.create(email: "test@test", login: "test")
    @page = Page.create(title: @page_title, author: @user)
  end

  def teardown
    @page.destroy
    @user.destroy
  end

  def test_root
    get "/"
    assert last_response.ok?
  end

  def test_session_cookie_is_named_wikimum_session
    # Cookie name must be `wikimum_session` (no dot) so nginx in front can
    # reference it as `$cookie_wikimum_session` for cache-bypass rules.
    # Populate the session so the cookie actually gets written — anonymous
    # GETs skip Set-Cookie now (see test_anonymous_get_does_not_set_a_session_cookie).
    env "rack.session", { login: @user.login, user_id: @user.id, starkast: true }
    get "/"
    cookie = last_response.headers["Set-Cookie"].to_s
    assert_match(/^wikimum_session=/, cookie,
      "expected wikimum_session= prefix, got: #{cookie.inspect}")
  end

  def test_anonymous_get_does_not_set_a_session_cookie
    # Layout reads `session[:login]` via the `logged_in?` helper, which loads
    # the session. Rack::Session::Cookie's commit logic then writes Set-Cookie
    # for every response that touched the session at all. We don't want that
    # for anonymous responses — both because there is no useful state to
    # persist and because the Set-Cookie header prevents nginx in front from
    # caching the response.
    get "/"

    refute_includes last_response.headers.fetch("Set-Cookie", ""), "rack.session=",
      "anonymous GET should not write a session cookie"
    refute_includes last_response.headers.fetch("Set-Cookie", ""), "wikimum_session=",
      "anonymous GET should not write a session cookie"
  end

  def test_root_sets_etag_header_for_anonymous_visitors
    get "/"
    assert last_response.ok?
    assert_match(/-p-n\b/, last_response.headers["ETag"].to_s,
      "anonymous ETag should end with -p-n, got #{last_response.headers["ETag"].inspect}")
  end

  def test_root_returns_304_when_etag_matches
    get "/"
    etag = last_response.headers["ETag"]
    refute_nil etag

    header "If-None-Match", etag
    get "/"

    assert_equal 304, last_response.status
    assert_empty last_response.body
  end

  def test_root_returns_200_for_an_etag_from_another_release
    ClimateControl.modify(RELEASE_COMMIT: "0" * 40) { get "/" }
    etag = last_response.headers["ETag"]

    header "If-None-Match", etag
    ClimateControl.modify(RELEASE_COMMIT: "1" * 40) { get "/" }

    assert_equal 200, last_response.status
  end

  def test_root_uses_one_bounded_query_and_renders_author
    # Create extra pages so the route can't accidentally fetch the whole
    # table — `Page.eager_graph(:author).all.first` without LIMIT would
    # materialise every page row joined with users in memory.
    extras = 3.times.map { |i| Page.create(title: "Extra #{i}", author: @user) }

    queries = capture_db_queries { get "/" }

    assert last_response.ok?
    assert_includes last_response.body, @page.title
    assert_match(/av\s+#{Regexp.escape(@user.login)}/, last_response.body,
      "expected author login rendered by _actions partial")
    assert_equal 1, queries.size,
      "GET / should use one DB query, got #{queries.size}: #{queries.inspect}"
    assert_match(/LIMIT 1\b/i, queries.first,
      "GET / must bound the page lookup with LIMIT 1, got: #{queries.first.inspect}")
  ensure
    extras&.each(&:destroy)
  end

  def test_anonymous_page_view_sends_revalidating_cache_control
    get "/#{CGI.escape(@page.slug)}"
    cc = last_response.headers["Cache-Control"].to_s
    assert_includes cc, "public"
    # no-cache forces browser revalidation on every navigation so a fresh
    # login-state chrome shows up immediately rather than after max-age expires.
    assert_includes cc, "no-cache"
    # s-maxage lets nginx (shared cache) hold the response longer than the
    # browser; revalidation against the upstream ETag stays cheap.
    assert_includes cc, "s-maxage=600"
  end

  def test_anonymous_index_sends_public_cache_control
    get "/list"
    cc = last_response.headers["Cache-Control"].to_s
    assert_includes cc, "public"
    assert_includes cc, "no-cache"
  end

  def test_flashed_page_is_not_cacheable
    get "/new"
    follow_redirect!

    assert last_response.ok?
    assert_includes last_response.body, "logged in to create a new page"
    assert_includes last_response.headers["Cache-Control"].to_s, "no-store",
      "a response showing a flash must not be cacheable"
  end

  def test_page
    get "/#{CGI.escape(@page.slug)}"
    assert last_response.body.include?(@page_title)
    assert last_response.ok?
  end

  def test_page_sets_etag_header_for_anonymous_visitors
    get "/#{CGI.escape(@page.slug)}"
    assert last_response.ok?
    # Encoded suffix: -<a|p>-<s|u> = anonymous, not starkast
    assert_match(/-p-n\b/, last_response.headers["ETag"].to_s,
      "anonymous ETag should end with -p-n, got #{last_response.headers["ETag"].inspect}")
  end

  def test_page_returns_304_when_etag_matches
    get "/#{CGI.escape(@page.slug)}"
    etag = last_response.headers["ETag"]
    refute_nil etag

    header "If-None-Match", etag
    get "/#{CGI.escape(@page.slug)}"

    assert_equal 304, last_response.status
    assert_empty last_response.body
  end

  def test_page_does_not_304_anonymous_request_holding_a_logged_in_etag
    # Anonymous request, but the browser is presenting an etag that would
    # only have been issued for a logged-in audience. The server's etag for
    # this request bucket differs (audience suffix), so If-None-Match must
    # not match — full 200 response, not 304.
    # Quoted per HTTP ETag syntax (Sinatra's `etag` helper wraps values).
    fake_authed_etag = %("#{[@page.sha1, "x", "a", "u"].join("-")}")
    header "If-None-Match", fake_authed_etag

    get "/#{CGI.escape(@page.slug)}"

    assert_equal 200, last_response.status,
      "anonymous request must not 304 against a logged-in audience etag"
  end

  def test_page_show_uses_one_query_and_renders_author
    queries = []
    counting = Logger.new(File::NULL).tap do |l|
      l.define_singleton_method(:add) do |_severity, message = nil, progname = nil|
        sql = message || progname
        queries << sql if sql.is_a?(String)
        true
      end
    end
    DB.loggers << counting
    begin
      get "/#{CGI.escape(@page.slug)}"
    ensure
      DB.loggers.delete(counting)
    end

    assert last_response.ok?
    assert_includes last_response.body, @page_title
    assert_match(/av\s+#{Regexp.escape(@user.login)}/, last_response.body, "expected author login rendered by _actions partial")
    assert_equal 1, queries.size, "GET /:slug should use one DB query, got #{queries.size}: #{queries.inspect}"
    assert_match(/LIMIT 1\b/i, queries.first,
      "GET /:slug must bound the page lookup with LIMIT 1, got: #{queries.first.inspect}")
  end

  def test_nonexistent_page_is_a_cacheable_404
    queries = []
    counting = Logger.new(File::NULL).tap do |l|
      l.define_singleton_method(:add) do |_severity, message = nil, progname = nil|
        sql = message || progname
        queries << sql if sql.is_a?(String)
        true
      end
    end
    DB.loggers << counting
    begin
      get "/#{SecureRandom.hex}"
    ensure
      DB.loggers.delete(counting)
    end

    assert_equal 404, last_response.status
    assert_includes last_response.body, "Sidan finns inte"
    assert_includes last_response.body, '<meta content="noindex" name="robots">'
    assert_includes last_response.headers["Cache-Control"].to_s, "public"
    assert_nil last_response.headers["Set-Cookie"]
    assert_equal 1, queries.size, "missing page should use one DB query, got #{queries.inspect}"
  end

  def test_page_lookup_handles_legacy_mixed_case_slug
    # Pages created before Slug.slugify started downcasing kept their title's
    # original casing in the slug column. The route normalizes the request
    # slug through Slug.slugify (which lowercases), so a stored slug like
    # 'Öppettider' would never match and the visitor was redirected to
    # /new/öppettider. See GitHub issue #138.
    @page.this.update(slug: "Öppettider")

    get "/#{CGI.escape("Öppettider")}"

    assert last_response.ok?,
      "GET /Öppettider should find a page stored with legacy uppercase slug, " \
      "got #{last_response.status} -> #{last_response["Location"].inspect}"
    assert_includes last_response.body, @page_title
  end

  def test_revision_lookup_handles_legacy_mixed_case_slug
    # Revise! copies the page's slug into the revision row, so revisions of
    # legacy pages inherited the same mixed-case slug as the page itself.
    # /:slug/:revision must match them case-insensitively too.
    @page.revise!
    revision = Revision.where(page_id: @page.id, revision: 1).first
    revision.this.update(slug: "Öppettider")

    get "/#{CGI.escape("Öppettider")}/1"

    assert last_response.ok?,
      "GET /Öppettider/1 should find a revision stored with legacy uppercase slug, " \
      "got #{last_response.status} -> #{last_response["Location"].inspect}"
    assert_includes last_response.body, @page_title
  ensure
    revision&.destroy
  end

  def test_nonexistent_revision_is_a_404
    get "/#{SecureRandom.hex}/1"

    assert_equal 404, last_response.status
    assert_includes last_response.headers["Cache-Control"].to_s, "public"
  end

  def test_page_with_space_in_slug_redirects_to_underscore
    get "/Foo%20bar"

    assert_equal 301, last_response.status
    assert_equal "/foo_bar", URI(last_response["Location"]).path
  end

  def test_new
    get "/new"

    assert_equal 302, last_response.status
    assert_equal "/", URI(last_response["Location"]).path
    follow_redirect!
    assert last_response.body.include?("You need to be logged in to create a new page!")
  end

  def test_new_slug
    random_slug = SecureRandom.hex
    get "/new/#{random_slug}"

    assert_equal 302, last_response.status
    assert_equal "/", URI(last_response["Location"]).path
    follow_redirect!
    assert last_response.body.include?("You need to be logged in to create a new page!")
  end

  def test_page_edit_view
    slug = CGI.escape(@page.slug)

    get "/#{slug}/edit"

    redirect_location = last_response["Location"]
    assert_equal 302, last_response.status
    assert_equal "/#{slug}", URI(redirect_location).path
    follow_redirect!
    assert last_response.body.include?("Not authorized to edit!")
  end

  def test_nonexistent_page_edit_view
    random_slug = SecureRandom.hex
    get "/#{random_slug}/edit"

    redirect_location = last_response["Location"]
    assert_equal 302, last_response.status
    assert_equal "/#{random_slug}", URI(redirect_location).path
  end

  def test_latest
    @page.this.update(comment: "Important note", revision: 7)
    get "/latest"
    assert last_response.body.include?("<h2>#{Time.now.to_date}</h2>")
    assert last_response.body.include?("av #{@user.login}")
    assert last_response.body.include?("(7)")
    assert last_response.body.include?("Important note")
    assert last_response.ok?
  end

  def test_list
    get "/list"
    assert last_response.body.include?(">#{@page.title}</a>")
    assert last_response.ok?
  end

  def test_search_renders_multiple_hits_with_a_single_query
    other = Page.create(
      title: "Other Test Page",
      description: "Sökbeskrivning för test",
      author: @user,
    )
    queries = capture_db_queries { get "/search?q=test" }

    assert last_response.ok?
    assert last_response.body.include?(">#{@page.title}</a>"), "expected setup page title in body"
    assert last_response.body.include?(">#{other.title}</a>"), "expected second page title in body"
    assert last_response.body.include?("Sökbeskrivning för test"), "expected description in body"
    assert_equal 1, queries.size, "expected /search to use one DB query, got #{queries.size}: #{queries.inspect}"
  ensure
    other&.destroy
  end

  def test_search_no_hits_renders_in_place
    random_query = SecureRandom.hex
    get "/search", q: random_query

    assert last_response.ok?, "expected 200, got #{last_response.status}"
    assert last_response.body.include?("Din sökning gav inga träffar")
    assert last_response.body.include?("Sökresultat")
  end

  def test_search_results_are_noindex
    other_page = Page.create(title: "Test annan sida", author: @user)
    get "/search?q=Test"

    assert last_response.ok?
    assert_match(/name=['"]robots['"]/, last_response.body)
    assert_match(/content=['"]noindex['"]/, last_response.body)
  ensure
    other_page&.destroy
  end

  def capture_db_queries
    logger = Logger.new(File::NULL)
    captured = []
    logger.define_singleton_method(:add) do |_severity, message = nil, progname = nil|
      sql = message || progname
      captured << sql if sql.is_a?(String)
      true
    end
    DB.loggers << logger
    yield
    captured
  ensure
    DB.loggers.delete(logger) if logger
  end

  def test_user
    get "/user"
    follow_redirect!
    assert_equal "http://example.org/", last_request.url
    assert last_response.ok?
  end

  def test_user_logged_in
    env "rack.session", { login: @user.login, user_id: @user.id, starkast: true }
    get "/user"
    assert last_response.ok?
  end

  def test_authorize
    client_id = "fake_client_id"
    referer   = "http://fake/referer"

    ClimateControl.modify(GITHUB_BASIC_CLIENT_ID: client_id) do
      header "Referer", referer
      get "/authorize"
    end

    redirect_location = last_response['Location']

    assert_equal 302, last_response.status
    assert redirect_location.include?(client_id)
    assert redirect_location.include?(URI(referer).path)
    assert redirect_location.include?("state=")
  end

  def test_text_the_database_cannot_store_is_a_bad_request
    %w[/%00 /%ff /%ff.md /%ff/edit /search?q=%00 /search?q=%ff /search.md?q=%00 /search?q[]=%ff].each do |path|
      get path

      assert_equal 400, last_response.status, path
    end
  end

  def test_excessive_parameters_are_a_bad_request
    ["a#{"[b]" * 200}=1", (["a=1"] * 5000).join("&")].each do |query|
      ["/list", "/user", "/authorize", "/.api/pages/1"].each do |path|
        get "#{path}?#{query}"

        assert_equal 400, last_response.status, path
      end
    end
  end

  def test_numbers_beyond_the_database_range_are_not_found
    author = User.create(login: "numbers")
    page = Page.create(title: "Numbers", author:)
    huge = 10**20

    ["/numbers/#{huge}", "/numbers/#{huge}.md", "/numbers/uploads/#{huge}"].each do |path|
      get path

      assert_equal 404, last_response.status, path
    end
  ensure
    page&.destroy
    author&.destroy
  end

  def test_head_is_answered_like_get
    head "/list"

    assert_equal 200, last_response.status
    assert_empty last_response.body
    assert_nil last_response["Set-Cookie"]
  end

  def test_authorize_without_referer
    get "/authorize"

    assert_equal 400, last_response.status
  end

  def test_authorize_with_ampersands_in_referer_adds_no_parameters
    ClimateControl.modify(GITHUB_BASIC_CLIENT_ID: "ours") do
      header "Referer", "http://fake/a&client_id=evil"
      get "/authorize"
    end

    parameters = URI.decode_www_form(URI(last_response["Location"]).query)
    assert_equal %w[scope client_id redirect_uri state], parameters.map(&:first)
    assert_equal "http://fake/authorize/callback/a&client_id=evil", parameters.to_h["redirect_uri"]
  end

  def test_authorize_with_malformed_referer
    ClimateControl.modify(GITHUB_BASIC_CLIENT_ID: "ours") do
      ["", ":", "nonsense", "http://", "http://fake/%", "http://fake/\u00e5"].each do |referer|
        header "Referer", referer
        get "/authorize"

        assert_equal 400, last_response.status, referer
      end
    end
  end

  def test_authorize_requests_read_org_scope
    # Without read:org the membership check 302s and starkast? is always false.
    ClimateControl.modify(GITHUB_BASIC_CLIENT_ID: "fake_client_id") do
      header "Referer", "http://fake/referer"
      get "/authorize"
    end

    assert_includes last_response["Location"], "read:org"
  end

  # What bin/api does, but in this process where GitHub can be stubbed
  def with_login_server
    Dir.mktmpdir do |dir|
      path = File.join(dir, "api.sock")
      login = GithubLogin.new
      server = JsonServer.new(path, log: App.log) { |request| login.identify(request[:code]) }
      server.listen
      running = Thread.new { server.run }
      App.login_client = LoginClient.new(path)
      yield
    ensure
      App.login_client = nil
      server&.stop
      running&.join
    end
  end

  # Goes through the whole login as a GitHub user with the ID 123
  def authorize_as(user, member:)
    access_token = "fake_access_token"
    code = "fake_code"
    client_id = "fake_github_client_id"
    client_secret = "fake_github_secret"

    github_api_credentials = {
      GITHUB_BASIC_CLIENT_ID: client_id,
      GITHUB_BASIC_SECRET_ID: client_secret,
    }

    github_api_headers = {
      "Authorization" => "Bearer #{access_token}",
    }

    ClimateControl.modify(github_api_credentials) do
      header "Referer", "http://#{current_session.default_host}/"
      get "/authorize"
      state = last_response["Location"][/[?&]state=([^&]+)/, 1]

      stub_request(:post, GithubLogin::ACCESS_TOKEN_URL)
        .with(body: { client_id: client_id, client_secret: client_secret, code: code })
        .to_return(body: { access_token: access_token }.to_json)

      stub_request(:get, "https://api.github.com/user")
        .with(headers: github_api_headers)
        .to_return_json(body: { id: 123, login: user })

      stub_request(:get, "https://api.github.com/orgs/starkast/members/#{user}")
        .with(headers: github_api_headers)
        .to_return(status: member ? 204 : 302)

      with_login_server { get "/authorize/callback?code=#{code}&state=#{state}" }
    end
  end

  def test_authorize_callback
    user = "fake_user"

    authorize_as(user, member: true)

    assert_equal 302, last_response.status
    assert_equal "http://#{current_session.default_host}/", last_response["Location"]
    assert_equal user, last_request.session[:login]
    assert_equal({ id: 123, login: user }, last_request.session[:user_info])
    assert_same true, last_request.session[:starkast]
    assert_equal user, User.first(github_id: 123).login
  ensure
    User.where(github_id: 123).delete
  end

  def test_only_members_can_log_in
    authorize_as("stranger", member: false)

    assert_equal 403, last_response.status
    assert_nil User.first(github_id: 123)
    assert_match(/^wikimum_session=;/, last_response["Set-Cookie"].to_s,
      "a session cookie that's left behind keeps the visitor out of nginx's page cache")

    get "/"
    assert_includes last_response.body, "Authorize (GitHub)"
  end

  def test_refused_changes_only_redirect_back_to_our_own_pages
    {
      "http://#{current_session.default_host}/list" => "/list",
      "https://github.com/Starkast/wikimum/issues/6" => "/",
    }.each do |referrer, path|
      header "Referer", referrer
      post "/new", title: "x"

      assert_equal 302, last_response.status
      assert_equal path, URI(last_response["Location"]).path, referrer
    end
  end

  def test_nobody_is_logged_in_when_github_refuses
    stub_request(:post, GithubLogin::ACCESS_TOKEN_URL).to_return_json(body: { error: "bad_verification_code" })
    env "rack.session", { state: "ours" }

    ClimateControl.modify(GITHUB_BASIC_CLIENT_ID: "id", GITHUB_BASIC_SECRET_ID: "secret") do
      error = assert_raises(LoginClient::Error) do
        with_login_server { get "/authorize/callback?code=old&state=ours" }
      end
      assert_equal "GitHub refused: bad_verification_code", error.message
    end
    assert_nil last_request.session[:login]
  end

  def test_nobody_is_logged_in_when_the_login_process_is_down
    env "rack.session", { state: "ours" }
    App.login_client = LoginClient.new("/nonexistent/api.sock")

    assert_raises(JsonClient::Error) { get "/authorize/callback?code=code&state=ours" }
    assert_nil last_request.session[:login]
  ensure
    App.login_client = nil
  end

  def test_authorize_callback_no_code
    get "/authorize/callback"

    assert_equal 404, last_response.status
    assert_equal "No code", last_response.body
  end

  def test_footer
    get "/"

    footer_html = <<~HTML
      <div id="footer">
      <hr>
      <ul>
      <li>
      <a href="/cookies">Om cookies</a>
      </li>
      <li>
      dev
      (<a href="https://github.com/Starkast/wikimum/commit/#{AppMetadata.commit}">#{AppMetadata.short_commit}</a>)
      </li>
      <li>
      <img alt="Starkast" src="/favicon.ico">
      </li>
      </ul>

      </div>
    HTML

    assert last_response.body.include?(footer_html)
  end
end
