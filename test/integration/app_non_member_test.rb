# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../integration_test_helper"

# Only members can log in, but this is a session from before that was required.
# Those don't say when the user logged in.
class AppNonMemberTest < Minitest::Test
  include Rack::Test::Methods

  def app
    STATIC_APP
  end

  def setup
    @user = User.create(login: "stranger")
    @page = Page.create(title: "Public", content: "original", author: @user)
    @concealed = Page.create(title: "Concealed", content: "secret", author: @user, visibility: Page::CONCEALED)
    @upload = Upload.create(page: @page, author: @user, filename: "a.txt", content_type: "text/plain", data: Sequel.blob("a"))

    session = { login: @user.login, user_id: @user.id, starkast: false }
    env "rack.session", session
    header "X-CSRF-Token", Rack::Protection::AuthenticityToken.token(session)
  end

  def teardown
    @upload.destroy if @upload.exists?
    [@page, @concealed].each(&:destroy)
    @user.destroy
  end

  def assert_refused
    yield

    assert_equal 302, last_response.status
    assert_equal "/", URI(last_response["Location"]).path
  end

  def test_changes_are_refused
    pages = Page.count

    assert_refused { post "/new", title: "New" }
    assert_refused { post "/link-title", url: "https://example.com" }
    [@page, @concealed].each do |page|
      assert_refused { post "/#{page.slug}", title: "Changed", sha1: page.sha1 }
      assert_refused { post "/#{page.slug}/preview", content: "x" }
      assert_refused { post "/#{page.slug}/uploads", file: "x" }
      assert_refused { post "/#{page.slug}/bots", name: "bot" }
      assert_refused { post "/#{page.slug}/bots/1/revoke" }
    end
    assert_refused { delete "/#{@page.slug}/uploads/#{@upload.id}" }

    assert_equal pages, Page.count
    assert_equal "Public", @page.reload.title
    assert_empty @page.bot_credentials
    assert_predicate @upload, :exists?
  end

  def test_forms_are_refused
    ["/new", "/new/page", "/user"].each do |path|
      assert_refused { get path }
    end

    get "/#{@page.slug}/edit"
    assert_equal "/#{@page.slug}", URI(last_response["Location"]).path

    %w[uploads sha1 bots].each do |path|
      get "/#{@page.slug}/#{path}"

      assert_equal 401, last_response.status, path
    end
  end

  def test_concealed_pages_look_missing
    get "/#{@concealed.slug}"
    assert_equal 404, last_response.status

    get "/missing"
    assert_equal 404, last_response.status

    ["/list", "/latest", "/search?q=secret"].each do |path|
      get path

      refute_includes last_response.body, %(href="/#{@concealed.slug}"), path
    end
  end

  def test_nothing_to_edit_with_is_shown
    get "/#{@page.slug}"

    assert_equal 200, last_response.status
    assert_includes last_response.body, "Authorize (GitHub)"
    refute_includes last_response.body, %(href="/#{@page.slug}/edit")
    refute_includes last_response.body, 'href="/new"'
  end
end
