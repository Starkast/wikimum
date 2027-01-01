# frozen_string_literal: true

require "cgi/escape"
require "securerandom"

require_relative "../test_helper"
require_relative "../integration_test_helper"

class AppLoggedInTest < Minitest::Test
  include Rack::Test::Methods

  def app
    STATIC_APP
  end

  def ensure_logged_in_user(user)
    session = session_for(user)
    env "rack.session", session
    header "X-CSRF-Token", Rack::Protection::AuthenticityToken.token(session)
  end

  def setup
    @page_title = "Test Page ÅÄÖ"
    @user = User.create(email: "test@test", login: "test")
    @page = Page.create(title: @page_title, author: @user)

    ensure_logged_in_user(@user)
  end

  def teardown
    @page.revisions.each(&:destroy)
    @page.destroy
    @user.destroy
  end

  def test_nonexistent_page_redirects_to_new
    random_slug = SecureRandom.hex
    get "/#{random_slug}"

    assert_equal 302, last_response.status
    assert_equal "/new/#{random_slug}", URI(last_response["Location"]).path
  end

  def test_saving_a_nonexistent_page_is_a_404
    post "/#{SecureRandom.hex}", title: "x"

    assert_equal 404, last_response.status
  end

  def test_creating_a_page_requires_a_title_with_a_slug
    [nil, "", "%", "!!!"].each do |title|
      post "/new", { title:, content: "x" }.compact

      assert_equal 400, last_response.status, title
    end
  end

  def test_text_fields_must_be_text
    %w[title content description comment].each do |field|
      ["/new", "/#{@page.slug_for_uri}", "/#{@page.slug_for_uri}/preview"].each do |path|
        post path, { "title" => "x", "sha1" => @page.sha1 }.merge(field => ["y"])

        assert_equal 400, last_response.status, "#{path} #{field}"
      end
    end
    assert_equal @page_title, @page.reload.title
  end

  def test_nonexistent_revision_redirects_to_page
    random_slug = SecureRandom.hex
    get "/#{random_slug}/1"

    assert_equal 302, last_response.status
    assert_equal "/#{random_slug}", URI(last_response["Location"]).path
  end

  def test_redirects_percent_encode_non_ascii_slugs
    encoded = CGI.escape("åäö")
    {
      "/#{encoded}" => "/new/#{encoded}",
      "/#{encoded}/1" => "/#{encoded}",
      "/#{encoded}/edit" => "/new/#{encoded}",
      "/#{encoded}/" => "/#{encoded}",
    }.each do |path, location|
      get path

      assert_equal location, URI(last_response["Location"]).path, "GET #{path}"
    end
  end

  def test_single_search_hit_redirect_percent_encodes_slug
    get "/search", q: "ÅÄÖ"

    assert_equal "/#{@page.slug_for_uri}", URI(last_response["Location"]).path
  end

  def test_logged_in_response_still_sets_session_cookie
    # Counterpart to test_anonymous_get_does_not_set_a_session_cookie in
    # app_not_logged_in_test: the skip-empty-session after-filter must NOT
    # suppress Set-Cookie when the session actually holds login data.
    get "/"
    refute_empty last_response.headers["Set-Cookie"].to_s,
      "logged-in responses must continue to write Set-Cookie"
  end

  def test_logout_deletes_the_session_cookie
    # POST /authorize/reset must send a *deletion* Set-Cookie (empty value +
    # past expiry), not just a fresh signed empty session. Otherwise the
    # browser keeps a non-empty wikimum_session value, which keeps tripping
    # nginx's `proxy_cache_bypass $cookie_wikimum_session` on every
    # subsequent anonymous request (X-Cache-Status: BYPASS
    # instead of HIT).
    post "/authorize/reset"

    assert_equal 302, last_response.status
    set_cookie = last_response.headers["Set-Cookie"].to_s
    assert_match(/^wikimum_session=;/, set_cookie,
      "logout cookie should be the deletion form (empty value), got: #{set_cookie.inspect}")
    assert_match(/expires=Thu, 01 Jan 1970/i, set_cookie,
      "logout cookie should expire in the past so the browser drops it, got: #{set_cookie.inspect}")
  end

  def test_other_sites_cannot_log_anyone_out
    header "X-CSRF-Token", nil

    post "/authorize/reset"
    assert_equal 403, last_response.status
    get "/authorize/reset"
    assert_equal 404, last_response.status

    get "/user"
    assert_equal 200, last_response.status
  end

  def test_logged_in_page_view_sends_private_no_store_cache_control
    get "/#{CGI.escape(@page.slug)}"
    cc = last_response.headers["Cache-Control"].to_s
    assert_includes cc, "private"
    assert_includes cc, "no-store"
  end

  def test_logged_in_responses_are_not_stored
    path = "/#{CGI.escape(@page.slug)}"
    ["/user", "/search?q=no-such-page", "/search.md?q=x", "#{path}/bots", "#{path}/uploads", "#{path}/sha1"].each do |url|
      get url
      assert_equal 200, last_response.status, url
      assert_equal "private, no-store", last_response["Cache-Control"], url
    end
  end

  def test_going_back_to_a_draft_does_not_fetch_the_form_again
    path = "/#{CGI.escape(@page.slug)}"
    ["#{path}/edit", "/new", "/new/foo"].each do |url|
      get url
      assert_equal 200, last_response.status, url
      assert_equal "private, no-cache", last_response["Cache-Control"], url
    end

    post path, title: @page.title, content: "draft", sha1: "old"
    assert_equal 409, last_response.status
    assert_equal "private, no-cache", last_response["Cache-Control"]
  end

  def test_create_page
    title = "Foo Bar Åäö"
    post "/new", title:, content: "foo bar baz"

    redirect_location = last_response["Location"]
    slug = "foo_bar_åäö"
    page = Page.find(slug:)

    assert_equal title, page.title
    assert_equal 302, last_response.status
    assert_equal "/foo_bar_%C3%A5%C3%A4%C3%B6", URI(redirect_location).path
  ensure
    page.destroy
  end

  def test_create_existing_page
    title = "Foo Bar"
    content = "foo bar baz"
    page = Page.create(title:, author: @user)

    post "/new", { title:, content: }

    assert_includes last_response.body, content
    assert_equal 200, last_response.status
  ensure
    page.destroy
  end

  def test_page_edit_view
    get "/#{CGI.escape(@page.slug)}/edit"

    assert last_response.body.include?(@page_title)
    assert_includes last_response.body, 'value="crawlable"',
      "edit form should offer the crawlable visibility option"
    assert last_response.ok?
  end

  def test_edit_can_make_page_crawlable
    refute_predicate @page.reload, :crawlable?

    post "/#{CGI.escape(@page.slug)}", title: @page.title, sha1: @page.sha1, visibility: "crawlable"

    assert_equal 302, last_response.status
    assert_predicate @page.reload, :crawlable?,
      "any logged-in editor should be able to make a page crawlable"
  end

  def test_page_etag_encodes_logged_in_audience
    get "/#{CGI.escape(@page.slug)}"
    assert last_response.ok?
    assert_match(/-a-n\b/, last_response.headers["ETag"].to_s,
      "logged-in ETag should end with -a-n, got #{last_response.headers["ETag"].inspect}")
  end

  def test_page_edit_no_payload
    post "/#{CGI.escape(@page.slug)}"

    assert_equal 400, last_response.status
    assert_equal "Missing title", last_response.body
  end

  def test_page_edit
    assert_nil @page.reload.content

    post "/#{CGI.escape(@page.slug)}", title: @page.title, sha1: @page.sha1, content: "foo bar"

    redirect_location = last_response["Location"]
    assert_equal 302, last_response.status
    assert_equal "/#{CGI.escape(@page.slug)}", URI(redirect_location).path
    assert_equal "foo bar", @page.reload.content
  end

  def test_api_is_still_a_wiki_slug
    @page.update(slug: "api")

    get "/api"
    assert_equal 200, last_response.status
    get "/api/edit"
    assert_equal 200, last_response.status
    assert_includes last_response.body, @page.sha1
  end

  def test_page_edit_form_carries_sha1
    get "/#{CGI.escape(@page.slug)}/edit"

    assert_includes last_response.body, %(name="sha1" type="hidden" value="#{@page.sha1}")
  end

  def test_page_edit_rejects_stale_sha1
    stale_sha1 = @page.sha1
    @page.update(content: "written meanwhile")

    post "/#{CGI.escape(@page.slug)}", title: @page.title, sha1: stale_sha1, content: "my draft"

    assert_equal 409, last_response.status
    assert_includes last_response.body, "my draft"
    assert_includes last_response.body, %(name="sha1" type="hidden" value="#{@page.reload.sha1}")
    assert_equal "written meanwhile", @page.content
  end

  def test_page_sha1_for_change_polling
    get "/#{CGI.escape(@page.slug)}/sha1"

    assert_equal 200, last_response.status
    assert_equal @page.sha1, last_response.body
    assert_includes last_response.headers["Cache-Control"], "no-store"
  end

  def test_page_sha1_requires_login
    env "rack.session", {}

    get "/#{CGI.escape(@page.slug)}/sha1"

    assert_equal 401, last_response.status
  end

  def test_page_edit_rejects_missing_sha1
    post "/#{CGI.escape(@page.slug)}", title: @page.title, content: "blind write"

    assert_equal 409, last_response.status
    assert_nil @page.reload.content
  end

  def test_page_preview
    post "/#{CGI.escape(@page.slug)}/preview", title: @page.title,
                                               content: "## Foo Bar"

    assert 200, last_response.status
    assert last_response.body.include?("<h2>Foo Bar</h2>")
  end
end
