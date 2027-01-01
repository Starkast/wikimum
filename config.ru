# frozen_string_literal: true

$stdout.sync = true
$stderr.sync = true

require 'rack/ssl-enforcer'

# Connects to the database
require_relative 'config/app'

use ErrorLog

if App.test_lowlevel_error_handler?
  require_relative "lib/broken_app"

  use BrokenApp
end

if App.redirect_to_https?
  options = if App.development?
    { https_port: App.ssl_port, hsts: false }
  else
    { hsts: { subdomains: false } }
  end

  use Rack::SslEnforcer, options
end

use Rack::Session::Cookie,
  key: 'wikimum_session',
  same_site: :lax,
  secure: App.redirect_to_https?,
  secrets: ENV.fetch('SESSION_SECRET'),
  expire_after: User::SESSION_LIFETIME

use Rack::Static, {
  root: "public",
  urls: ["/stylesheets", "/images", "/javascripts", "/favicon.ico"],
  cache_control: "public,max-age=#{365 * 24 * 3600}"
}

if App.maintenance_mode?
  require_relative "lib/maintenance_mode_app"

  use MaintenanceModeApp
end

map "/authorize" do
  run AuthorizeController
end

map "/user" do
  run UserController
end

map "/.api" do
  run ApiController
end

run PageController
