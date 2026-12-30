# frozen_string_literal: true

require "rbconfig"
require "tmpdir"

# Limits what a compromised process can do, with OpenBSD's pledge(2) and
# unveil(2). Other systems have neither, there the app runs unconfined.
module Sandbox
  ROOT = File.expand_path("../..", __dir__)
  POSTGRES_SOCKET = "/tmp/.s.PGSQL.5432"

  # proc and exec are for pg_dump, dns for GitHub, Sentry and link titles, getpw
  # for libpq, which looks up the user to connect as, and prot_exec for YJIT.
  # With error, what isn't promised fails instead of killing the worker and the
  # other requests it's serving.
  WEB_PROMISES = "stdio rpath wpath cpath inet unix dns getpw proc exec prot_exec error"

  WEB_SYSTEM_PATHS = {
    "/dev/null" => "rwc",
    "/etc/hosts" => "r",
    "/etc/resolv.conf" => "r",
    "/etc/ssl/cert.pem" => "r",
    "/usr/local/bin/pg_dump" => "rx",
    "/usr/local/lib" => "r",
    "/usr/share/zoneinfo" => "r",
    POSTGRES_SOCKET => "rw",
  }.freeze

  module_function

  def confine_web
    confine(promises: WEB_PROMISES, paths: web_paths)
  end

  # Returns whether the process is confined. It can't be undone.
  def confine(promises:, paths:)
    return false unless supported?

    require "pledge"
    require "unveil"

    # unveil first, pledging without the unveil promise locks it
    Pledge.unveil(paths)
    Pledge.pledge(promises)
    true
  rescue LoadError
    App.log.warn class: name, method: __method__, error: "Not confined, install the openbsd gem group"
    false
  end

  def supported?
    RUBY_PLATFORM.include?("openbsd")
  end

  def web_paths
    readable = [ROOT, RbConfig::CONFIG.fetch("prefix"), *Gem.path.select { File.directory?(_1) }]

    { **readable.to_h { [_1, "r"] }, Dir.tmpdir => "rwc", **WEB_SYSTEM_PATHS }
  end
end
