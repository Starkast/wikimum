# frozen_string_literal: true

require "base64"
require "cgi/escape"
require "json"
require "securerandom"

require_relative "../test_helper"
require_relative "../integration_test_helper"

class AppPageUploadsTest < Minitest::Test
  include Rack::Test::Methods

  def app
    STATIC_APP
  end

  def ensure_logged_in_user(user)
    session = { login: user.login, user_id: user.id, starkast: true }
    env "rack.session", session
    header "X-CSRF-Token", Rack::Protection::AuthenticityToken.token(session)
  end

  def setup
    @user = User.create(email: "test@test", login: "test")
    @page = Page.create(title: "Test Page", author: @user)
    ensure_logged_in_user(@user)
  end

  def teardown
    @page.uploads.each(&:destroy)
    @page.revisions.each(&:destroy)
    @page.destroy
    @user.destroy
  end

  def test_upload_file
    file_content = "Hello, World!"
    uploaded_file = Rack::Test::UploadedFile.new(
      StringIO.new(file_content),
      "text/plain",
      original_filename: "test.txt"
    )

    post "/#{CGI.escape(@page.slug)}/uploads", file: uploaded_file

    assert_equal 200, last_response.status

    response = JSON.parse(last_response.body)
    assert response["id"]
    refute_includes response["path"], "/test.txt"
    assert_includes response["markdown"], "[test.txt]"
  end

  def test_upload_image
    # 1x1 transparent PNG
    png_data = Base64.decode64(
      "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="
    )
    uploaded_file = Rack::Test::UploadedFile.new(
      StringIO.new(png_data),
      "image/png",
      original_filename: "test.png"
    )

    post "/#{CGI.escape(@page.slug)}/uploads", file: uploaded_file

    assert_equal 200, last_response.status

    response = JSON.parse(last_response.body)
    assert_includes response["markdown"], "![test.png]"
  end

  def test_get_upload
    upload = Upload.create(
      page: @page,
      author: @user,
      filename: "test.txt",
      content_type: "text/plain",
      data: Sequel.blob("Hello, World!")
    )

    get "/#{CGI.escape(@page.slug)}/uploads/#{upload.id}/test.txt"

    assert_equal 200, last_response.status
    assert last_response.content_type.start_with?("text/plain")
    assert_equal "Hello, World!", last_response.body
    assert_includes last_response.headers["cache-control"], "public"
  end

  def get_upload_with_type(content_type)
    upload = Upload.create(page: @page, author: @user, filename: "å \"f\".x", content_type:, data: Sequel.blob("<script>"))
    env "rack.session", {}
    get upload.path
  end

  def test_active_content_is_never_rendered_in_our_origin
    ["text/html", "TEXT/HTML", "image/svg+xml", "application/xhtml+xml"].each do |type|
      get_upload_with_type(type)

      assert_equal 200, last_response.status, type
      assert_equal "sandbox", last_response.headers["content-security-policy"], type
      assert_match(/\Aattachment; filename=/, last_response.headers["content-disposition"], type)
    end
  end

  def test_images_are_shown_inline
    # Browsers may pick the last type of a list, so only the first is sent
    ["image/png", "image/png,text/html"].each do |type|
      get_upload_with_type(type)

      assert_equal "image/png", last_response.content_type
      assert_nil last_response.headers["content-disposition"]
    end
  end

  def test_malformed_content_type_is_served_as_binary
    ["", "nonsense"].each do |type|
      get_upload_with_type(type)

      assert_equal 200, last_response.status
      assert_equal "application/octet-stream", last_response.content_type
    end
  end

  def test_upload_requires_a_file
    [nil, "abc", ["x"], { tempfile: "x" }].each do |file|
      post "/#{CGI.escape(@page.slug)}/uploads", { file: }.compact

      assert_equal 400, last_response.status, file.inspect
    end
  end

  def test_upload_metadata_must_be_utf8
    [["\xE5.png", "image/png"], ["a.png", "image/\xE5"]].each do |filename, type|
      assert_equal 400, post_multipart(filename, type).status
    end
    assert_empty @page.uploads

    assert_equal 200, post_multipart("å.png", "image/png").status
    assert_equal ["å.png"], @page.reload.uploads.map(&:filename)
  end

  # rack-test re-encodes filenames, so build the body by hand
  def post_multipart(filename, type)
    body = <<~BODY.gsub("\n", "\r\n").b
      --boundary
      Content-Disposition: form-data; name="file"; filename="#{filename}"
      Content-Type: #{type}

      x
      --boundary--
    BODY
    post "/#{CGI.escape(@page.slug)}/uploads", {}, input: body, "CONTENT_TYPE" => "multipart/form-data; boundary=boundary"
    last_response
  end

  def test_list_uploads_requires_login
    env "rack.session", {}
    get "/#{CGI.escape(@page.slug)}/uploads"

    assert_equal 401, last_response.status
  end

  def test_list_uploads
    Upload.create(
      page: @page,
      author: @user,
      filename: "file1.txt",
      content_type: "text/plain",
      data: Sequel.blob("content1")
    )
    Upload.create(
      page: @page,
      author: @user,
      filename: "file2.txt",
      content_type: "text/plain",
      data: Sequel.blob("content2")
    )

    get "/#{CGI.escape(@page.slug)}/uploads"

    assert_equal 200, last_response.status

    response = JSON.parse(last_response.body)
    assert_equal 2, response.length
    assert_equal "file1.txt", response[0]["filename"]
    assert_equal "file2.txt", response[1]["filename"]
  end

  def test_uploads_load_data_only_when_read
    Upload.create(
      page: @page,
      author: @user,
      filename: "test.txt",
      content_type: "text/plain",
      data: Sequel.blob("Hello, World!")
    )

    upload = @page.uploads.first

    refute upload.values.key?(:data)
    assert_equal "Hello, World!", upload.data
  end

  def test_delete_upload
    upload = Upload.create(
      page: @page,
      author: @user,
      filename: "test.txt",
      content_type: "text/plain",
      data: Sequel.blob("Hello, World!")
    )

    delete "/#{CGI.escape(@page.slug)}/uploads/#{upload.id}"

    assert_equal 200, last_response.status
    assert_nil Upload[upload.id]
  end

  def test_upload_rejects_files_over_the_size_limit
    with_max_upload_size(10) do
      oversized = Rack::Test::UploadedFile.new(
        StringIO.new("x" * 11),
        "text/plain",
        original_filename: "big.txt"
      )

      post "/#{CGI.escape(@page.slug)}/uploads", file: oversized
    end

    assert_equal 413, last_response.status
    assert Upload.where(page_id: @page.id).empty?
  end

  def with_max_upload_size(bytes)
    original = PageController::MAX_UPLOAD_SIZE
    PageController.send(:remove_const, :MAX_UPLOAD_SIZE)
    PageController.const_set(:MAX_UPLOAD_SIZE, bytes)
    yield
  ensure
    PageController.send(:remove_const, :MAX_UPLOAD_SIZE)
    PageController.const_set(:MAX_UPLOAD_SIZE, original)
  end

  def test_upload_requires_login
    env "rack.session", {}

    post "/#{CGI.escape(@page.slug)}/uploads", file: nil

    assert_equal 302, last_response.status
  end

  def test_get_upload_wrong_page
    other_page = Page.create(title: "Other Page", author: @user)
    upload = Upload.create(
      page: other_page,
      author: @user,
      filename: "test.txt",
      content_type: "text/plain",
      data: Sequel.blob("Hello, World!")
    )

    get "/#{CGI.escape(@page.slug)}/uploads/#{upload.id}/test.txt"

    assert_equal 404, last_response.status
  ensure
    upload&.destroy
    other_page&.destroy
  end

  def test_get_upload_concealed_page_unauthorized
    concealed_page = Page.create(title: "Concealed Page", author: @user, visibility: "concealed")
    upload = Upload.create(
      page: concealed_page,
      author: @user,
      filename: "secret.txt",
      content_type: "text/plain",
      data: Sequel.blob("Secret content")
    )

    env "rack.session", {}
    get "/#{CGI.escape(concealed_page.slug)}/uploads/#{upload.id}/secret.txt"

    assert_equal 404, last_response.status
  ensure
    upload&.destroy
    concealed_page&.destroy
  end

  def test_get_upload_concealed_page_as_starkast
    concealed_page = Page.create(title: "Concealed Page", author: @user, visibility: "concealed")
    upload = Upload.create(
      page: concealed_page,
      author: @user,
      filename: "secret.txt",
      content_type: "text/plain",
      data: Sequel.blob("Secret content")
    )

    env "rack.session", { login: @user.login, user_id: @user.id, starkast: true }
    get "/#{CGI.escape(concealed_page.slug)}/uploads/#{upload.id}/secret.txt"

    assert_equal 200, last_response.status
    assert_equal "Secret content", last_response.body
    assert_includes last_response.headers["cache-control"], "private"
  ensure
    upload&.destroy
    concealed_page&.destroy
  end
end
