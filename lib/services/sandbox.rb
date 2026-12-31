# frozen_string_literal: true

require "rbconfig"
require "tmpdir"

# Limits what a compromised process can do, with OpenBSD's pledge(2) and
# unveil(2). Other systems have neither, there the app runs unconfined.
module Sandbox
  ROOT = File.expand_path("../..", __dir__)
  POSTGRES_SOCKET = "/tmp/.s.PGSQL.5432"

  # getpw is for libpq, which looks up the user to connect as, and prot_exec for
  # YJIT.
  # With error, what isn't promised fails instead of killing the worker and the
  # other requests it's serving.
  WEB_PROMISES = "stdio rpath wpath cpath inet unix getpw prot_exec error"

  WEB_SYSTEM_PATHS = {
    "/dev/null" => "rwc",
    "/usr/local/lib" => "r",
    "/usr/share/zoneinfo" => "r",
    POSTGRES_SOCKET => "rw",
  }.freeze

  # bin/fetch and bin/api
  SERVICE_PROMISES = "stdio rpath inet unix dns error"

  SERVICE_SYSTEM_PATHS = {
    "/etc/hosts" => "r",
    "/etc/resolv.conf" => "r",
    "/etc/ssl/cert.pem" => "r",
  }.freeze

  module_function

  def confine_web
    confine(promises: WEB_PROMISES, paths: web_paths)
  end

  def confine_service
    confine(promises: SERVICE_PROMISES, paths: { **code_paths, **SERVICE_SYSTEM_PATHS })
  end

  # Returns whether the process is confined. It can't be undone.
  def confine(promises:, paths:)
    load_encodings
    return false unless supported?

    if ENV["SANDBOX"] == "off"
      App.log.warn class: name, method: __method__, message: "Not confined, SANDBOX=off"
      return false
    end

    require "pledge"
    require "unveil"

    # unveil first, pledging without the unveil promise locks it
    Pledge.unveil(paths)
    Pledge.pledge(promises)
    App.log.info class: name, method: __method__, pid: Process.pid, promises: promises
    true
  rescue LoadError
    App.log.warn class: name, method: __method__, error: "Not confined, install the openbsd gem group"
    false
  end

  # Ruby loads encodings and how to convert them when they're first used, which
  # fails once confined
  def load_encodings
    Encoding.name_list.each { |name| Encoding.find(name) }
    Encoding.list.each do |encoding|
      Encoding::Converter.new(encoding, Encoding::UTF_8)
    rescue Encoding::ConverterNotFoundError
      next
    end
  end

  def supported?
    RUBY_PLATFORM.include?("openbsd")
  end

  def web_paths
    paths = { **code_paths, Dir.tmpdir => "rwc", **WEB_SYSTEM_PATHS }
    # unveil fails if the directory is missing
    [App.fetch_socket, App.api_socket].each { paths[_1] = "rw" if File.directory?(File.dirname(_1)) }
    paths
  end

  def code_paths
    [ROOT, RbConfig::CONFIG.fetch("prefix"), *Gem.path.select { File.directory?(_1) }].to_h { [_1, "r"] }
  end
end
