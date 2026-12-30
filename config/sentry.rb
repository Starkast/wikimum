# frozen_string_literal: true

require "sentry-ruby"
require "httpx"
require "httpx/adapters/sentry"
require "logger"

require_relative "../lib/app"

Sentry.init do |config|
  config.sdk_logger = App.null_logger if App.test?
  config.sdk_logger.level = Logger::DEBUG

  # https://docs.sentry.io/platforms/ruby/configuration/releases/#release-health
  config.auto_session_tracking = false

  # send POST data send cookies
  # https://docs.sentry.io/platforms/ruby/migration/#removed-processors
  config.send_default_pii = true
  strip_authorization = lambda do |event, _hint|
    event.request&.headers&.delete("Authorization")
    event
  end
  config.before_send = strip_authorization
  config.before_send_transaction = strip_authorization

  # The visitor's mistakes, answered with 400
  config.excluded_exceptions += %w[Rack::BadRequest Sinatra::BadRequest]

  # `:httpx` is registered by httpx/adapters/sentry above but isn't in
  # Sentry's DEFAULT_PATCHES list, so it needs to be opted in.
  config.enabled_patches << :httpx
end
