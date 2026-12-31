# frozen_string_literal: true

# Logs unexpected errors as one line each, which Grafana groups and alerts on
# by error and location. Without the query string, it can have login codes.
class ErrorLog
  ROOT = File.expand_path("../..", __dir__)
  # The line has to be shorter than 1024 bytes, OpenBSD's logger(1) splits it
  LIMITS = { error: 80, location: 80, message: 350, request: 10, path: 150, user: 40, backtrace: 200 }.freeze
  LOCATION = /\A.+?:\d+/

  class << self
    def write(error, env)
      env ||= {}
      frames = app_frames(error)
      fields = {
        error: error.class, location: frames.first || error.backtrace&.first.to_s[LOCATION], message: error.message,
        request: env["REQUEST_METHOD"], path: env["PATH_INFO"], user: user(env), backtrace: frames.join(" ")
      }
      App.log.error class: name, **fields.to_h { |field, value| [field, cut(value, LIMITS.fetch(field))] }
    end

    private

    # To what it takes up in the log, where å is \u00E5
    def cut(value, limit)
      text = value.to_s.scrub[0, limit]
      text = text.chop while text.dump.bytesize > limit
      text
    end

    # Templates have relative paths, and Ruby's own frames start with <internal:
    def app_frames(error)
      error.backtrace.to_a
           .reject { |frame| frame.start_with?("<") }
           .map { |frame| File.expand_path(frame[LOCATION].to_s, ROOT) }
           .select { |path| path.start_with?("#{ROOT}/") && !path.start_with?("#{ROOT}/vendor/", __FILE__) }
           .map { |path| path.delete_prefix("#{ROOT}/") }
    end

    def user(env)
      env["rack.session"]&.[](:login)
    rescue StandardError
      nil
    end
  end

  def initialize(app)
    @app = app
  end

  # Sinatra answers with 500 and leaves the error here. Those that get past it
  # end up in Puma's lowlevel_error_handler.
  def call(env)
    response = @app.call(env)
    error = env["sinatra.error"]
    self.class.write(error, env) if error && response.first >= 500
    response
  end
end
