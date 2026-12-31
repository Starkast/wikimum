# frozen_string_literal: true

require "etc"
require "logger"
require "rack/utils"

require_relative "services/app_metadata"
require_relative "services/logfmt_logger"

class App
  class << self
    def db=(db)
      @db = db
    end

    def db
      @db
    end

    def port
      ENV.fetch("PORT", 3000).to_i
    end

    def ssl_port
      port - 1000
    end

    def env
      ENV.fetch("RACK_ENV", "development")
    end

    def production?
      env == "production"
    end

    def development?
      env == "development"
    end

    def test?
      env == "test"
    end

    def null_logger
      Logger.new(File.open(File::NULL, "w"))
    end

    def log
      @log ||= LogfmtLogger.new($stdout)
    end

    def log=(logger)
      @log = logger
    end

    def link_title_fetcher
      @link_title_fetcher ||= LinkTitleClient.new(fetch_socket)
    end

    def link_title_fetcher=(fetcher)
      @link_title_fetcher = fetcher
    end

    def login_client
      @login_client ||= LoginClient.new(api_socket)
    end

    def login_client=(client)
      @login_client = client
    end

    def fetch_socket
      ENV.fetch("FETCH_SOCKET") { File.expand_path("../tmp/fetch.sock", __dir__) }
    end

    def api_socket
      ENV.fetch("API_SOCKET") { File.expand_path("../tmp/api.sock", __dir__) }
    end

    # Who bin/api answers, in production the web workers run as another user
    def api_client_uid
      user = ENV.fetch("API_CLIENT_USER") { return Process.euid }
      Etc.getpwnam(user).uid
    end

    # Shared by Puma threads and the Sequel pool so every thread gets a connection
    def max_threads
      Integer(ENV.fetch("MAX_THREADS", 16))
    end

    def puma_debug_logging?
      thruthy? ENV["PUMA_DEBUG_LOGGING"]
    end

    def puma_request_logging?
      thruthy? ENV.fetch("PUMA_LOG_REQUESTS", true)
    end

    def maintenance_mode?
      thruthy? ENV["MAINTENANCE_MODE"]
    end

    def test_lowlevel_error_handler?
      thruthy? ENV["TEST_LOWLEVEL_ERROR_HANDLER"]
    end

    def localhost_ssl?
      return true if development?

      # to force use when "simulating" production
      thruthy? ENV["LOAD_LOCALHOST_SSL"]
    end

    def redirect_to_https?
      return true if production?

      thruthy? ENV["REDIRECT_TO_HTTPS"]
    end

    def thruthy?(value)
      %w(1 on true).include?(value.to_s)
    end

    def macos?
      # e.g. "arm64-darwin23"
      RUBY_PLATFORM.split("-").last.include?("darwin")
    end
  end

  if production?
    def self.cache_bust
      AppMetadata.release_version
    end
  else
    def self.cache_bust
      rand(10_000)
    end
  end
end
