# frozen_string_literal: true

require 'sinatra/base'
require_relative '../test_helper'

class SentryConfigTest < Minitest::Test
  CONFIG_PATH = File.expand_path("../../../config/sentry.rb", __FILE__)

  # `test/unit/page_test.rb` already loads `config.ru` at file-load time, which
  # runs `Sentry.init` with no DSN and registers an `at_exit { close }`. That
  # close fires before Minitest's run hook, leaving Sentry uninitialised when
  # tests execute. We `load` (not `require`) the file with a DSN set so
  # Sentry.init runs again here and `Sentry.configuration` is populated.
  def setup
    ENV["SENTRY_DSN"] = "https://public@sentry.example.com/1"
    load CONFIG_PATH
  end

  def test_bad_requests_are_not_reported
    [Rack::QueryParser::QueryLimitError.new, Sinatra::BadRequest.new].each do |error|
      refute Sentry.configuration.exception_class_allowed?(error), error.class
    end
    assert Sentry.configuration.exception_class_allowed?(RuntimeError.new)
  end
end
