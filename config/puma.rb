# frozen_string_literal: true

require "nio" # Puma does it in the workers, which fails once they're confined

require_relative "../lib/app"
require_relative "../lib/services/error_log"
require_relative "../lib/services/request_log"
require_relative "../lib/services/sandbox"

# Workers come from WEB_CONCURRENCY, default 0 (single mode). In cluster mode
# the master replaces crashed or hung workers.
threads 1, App.max_threads

preload_app!

port        App.port
environment App.env

debug        if App.puma_debug_logging?
log_requests if App.puma_request_logging?

if App.localhost_ssl?
  require "localhost" # https://github.com/socketry/localhost
  # SSL/TLS in development on port $PORT-1000 (port $PORT will redirect there)
  ssl_bind "0.0.0.0", App.ssl_port
end

lowlevel_error_handler do |ex, env, status|
  if App.test_lowlevel_error_handler?
    puts "puma lowlevel_error_handler ran with exception=#{ex.inspect}"
  end

  # 501 is for methods and encodings Puma doesn't know
  next [status, {}, ["Bad request\n"]] unless status == 500

  ErrorLog.write(ex, env)

  [status, {}, ["An error has occurred, and engineers have been informed.\n"]]
end

silence_fork_callback_warning

# preload_app! may connect in the master, don't share those sockets with workers
before_fork do
  App.db.disconnect
end

# Workers handle the requests, the master has to fork new ones
before_worker_boot do |index|
  Process.setproctitle("wikimum: web #{index}")
  Sandbox.confine_web
end
