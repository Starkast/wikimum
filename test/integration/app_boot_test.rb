# frozen_string_literal: true

require "net/http"
require "wait_for_it"

require_relative "../test_helper"
require_relative "../integration_test_helper"

class AppBootTest < Minitest::Test
  def command_from_procfile(worker: "web", procfile: "Procfile")
    # https://github.com/ddollar/foreman/blob/v0.86.0/lib/foreman/procfile.rb#L87
    regexp = /^([A-Za-z0-9_-]+):\s*(?<command>.+)$/.freeze

    lines = File.readlines(procfile)
    worker_line = lines.find { |line| line.start_with?("#{worker}:") }

    worker_line.match(regexp)[:command]
  end

  # App.ssl_port is 1000 lower, and ports below 1024 need root
  def random_free_port(host: "127.0.0.1")
    loop do
      port = TCPServer.open(host, 0) { |server| server.addr[1] }
      return port if port >= 2024
    end
  end

  def get_http_response(host: "localhost", port:)
    Net::HTTP.get_response(URI("http://#{host}:#{port}"))
  end

  def get_https_response(host: "localhost", port:)
    response = nil
    ssl_opts = {
      use_ssl: true,
      verify_mode: OpenSSL::SSL::VERIFY_NONE,
    }

    Net::HTTP.start(host, port, ssl_opts) do |https|
      response = https.get("/")
    end

    response
  end

  def mandatory_env(port:)
    {
      PGGSSENCMODE: "disable",
      PORT: port,
    }
  end

  def setup
    WebMock.disable_net_connect!(allow_localhost: true)
  end

  def teardown
    WebMock.disable_net_connect!
  end

  def test_app_lowlevel_error_handler
    port = random_free_port
    options = {
      timeout: 5,
      wait_for: /Listening on http:/,
      env: {
        RACK_ENV: "development",
        TEST_LOWLEVEL_ERROR_HANDLER: true, # adds broken middleware
      }.merge(mandatory_env(port:)),
    }

    WaitForIt.new(command_from_procfile, options) do |spawn|
      puts spawn.log.read if ENV.key?("DEBUG")

      get_http_response(port: port)

      assert spawn.wait("DEBUG -- sentry: ** [Sentry] Initializing")
      assert spawn.wait("puma lowlevel_error_handler ran")
      assert spawn.wait("at=error class=ErrorLog error=NoMethodError")
    end
  end

  def test_malformed_request_is_not_a_server_error
    port = random_free_port
    options = { timeout: 5, wait_for: /Listening on http:/, env: mandatory_env(port:) }

    WaitForIt.new(command_from_procfile, options) do |_spawn|
      response = Socket.tcp("localhost", port) do |socket|
        socket.write("GET /<script> HTTP/1.1\r\nHost: localhost\r\n\r\n")
        socket.read
      end

      assert_match(%r{\AHTTP/1\.\d 400 }, response)
    end
  end

  def test_unknown_method_is_not_logged_as_an_error
    port = random_free_port
    options = { timeout: 5, wait_for: /Listening on http:/, env: mandatory_env(port:) }

    WaitForIt.new(command_from_procfile, options) do |spawn|
      response = Socket.tcp("localhost", port) do |socket|
        socket.write("FOO / HTTP/1.1\r\nHost: localhost\r\n\r\n")
        socket.read
      end

      assert_match(%r{\AHTTP/1\.\d 501 }, response)
      refute_includes spawn.log.read, "ErrorLog"
    end
  end

  # Workers are confined on OpenBSD, see Sandbox
  def test_requests_are_logged_without_query_string
    port = random_free_port
    env = mandatory_env(port:).merge("PUMA_LOG_REQUESTS" => "1")
    options = { timeout: 5, wait_for: /Listening on http:/, env: }

    WaitForIt.new(command_from_procfile, options) do |spawn|
      Net::HTTP.get_response("localhost", "/authorize/callback?code=secret&state=x", port)

      assert spawn.wait(%r{"GET /authorize/callback HTTP/1\.1" \d{3} }), spawn.log.read
      refute_includes spawn.log.read, "secret"
    end
  end

  def test_app_cluster_mode
    port = random_free_port
    options = { timeout: 5, wait_for: /Worker 0 .*booted/, env: { WEB_CONCURRENCY: 1 }.merge(mandatory_env(port:)) }

    WaitForIt.new(command_from_procfile, options) do |_spawn|
      assert_equal "200", get_http_response(port:).code
      # Loads YAML, a native extension, on the first request
      assert_equal "200", Net::HTTP.get_response(URI("http://localhost:#{port}/list.md")).code
    end
  end

  # Only bin/fetch and bin/api make requests
  def test_web_workers_have_no_http_client
    script = 'require "rack/builder"; Rack::Builder.parse_file("config.ru"); print defined?(HTTPX).inspect'

    assert_equal "nil", IO.popen([RbConfig.ruby, "-W0", "-rbundler/setup", "-e", script], &:read).lines.last
  end

  def test_app_development_boot
    port = random_free_port
    options = {
      timeout: 5,
      wait_for: /Listening on http:/,
      env: {
        RACK_ENV: "development",
        REDIRECT_TO_HTTPS: true,
      }.merge(mandatory_env(port:)),
    }

    WaitForIt.new(command_from_procfile, options) do |spawn|
      puts spawn.log.read if ENV.key?("DEBUG")

      http_res   = get_http_response(port: port)
      https_port = port - 1000
      https_res  = get_https_response(port: https_port)

      # Test HTTP respone
      assert_equal ["https://localhost:#{https_port}/"], http_res.get_fields("location")
      assert_equal "301", http_res.code

      # Test HTTPS respone
      assert_equal "200", https_res.code
      refute https_res.key?("strict-transport-security")
    end
  end

  def test_app_production_boot
    port = random_free_port
    options = {
      timeout: 5,
      wait_for: /Listening on http:/,
      env: {
        RACK_ENV: "production",
        LOAD_LOCALHOST_SSL: true, # Tell Puma to bind TLS/SSL port, to simulate production
      }.merge(mandatory_env(port:)),
    }

    # Good to know:
    # command can not be prefixed with ENV variables due to use of "exec" in wait_for_it
    # https://github.com/zombocom/wait_for_it/blob/v0.2.1/lib/wait_for_it.rb#L179-L180
    WaitForIt.new(command_from_procfile, options) do |spawn|
      puts spawn.log.read if ENV.key?("DEBUG")

      http_res   = get_http_response(port: port)
      https_port = port - 1000
      https_res  = get_https_response(port: https_port)

      # Test HTTP respone, should redirect without any port in production
      assert_equal "301", http_res.code
      assert_equal ["https://localhost/"], http_res.get_fields("location")

      # Test HTTPS respone
      assert_equal "200", https_res.code
      assert_equal ["max-age=31536000"], https_res.get_fields("strict-transport-security")
    end
  end
end
