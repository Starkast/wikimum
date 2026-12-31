# frozen_string_literal: true

require "bundler/setup"
require "json"
require "socket"
require "tempfile"
require "zlib"

require_relative "../../lib/app"
require_relative "../../lib/services/link_title_fetcher"
require_relative "../../lib/services/sandbox"
require_relative "../../lib/services/url_validator"

TITLE = "<title>Smörgås</title>"

def response(body, type: "text/html", **headers)
  fields = { "Content-Type" => type, "Content-Length" => body.bytesize, "Connection" => "close", **headers }
  "HTTP/1.1 200 OK\r\n#{fields.map { |name, value| "#{name}: #{value}\r\n" }.join}\r\n".b + body.b
end

def attempt
  yield
  "allowed"
rescue SystemCallError => e
  e.class.name
end

RESPONSES = {
  utf8: response(TITLE),
  utf8_declared: response(TITLE, type: "text/html; charset=utf-8"),
  latin1: response(TITLE.encode("ISO-8859-1")),
  latin1_declared: response(TITLE.encode("ISO-8859-1"), type: "text/html; charset=iso-8859-1"),
  wrongly_declared: response(TITLE, type: "text/html; charset=shift_jis"),
  utf16_declared: response(TITLE, type: "text/html; charset=utf-16"),
  nonsense_declared: response(TITLE, type: "text/html; charset=nonsense"),
  gzip: response(Zlib.gzip(TITLE), "Content-Encoding" => "gzip"),
  deflate: response(Zlib.deflate(TITLE), "Content-Encoding" => "deflate"),
}.freeze

servers = RESPONSES.transform_values do |reply|
  TCPServer.new("127.0.0.1", 0).tap do |server|
    Thread.new do
      client = server.accept
      nil until client.gets == "\r\n"
      client.write(reply)
      client.close
    end
  end
end

LinkTitleFetcher.preload
App.log = LogfmtLogger.new(File::NULL)
Sandbox.confine_service

any_url = Module.new { def self.safe?(_url) = true }
http = LinkTitleFetcher.new.http.with(safe_private_ranges: ["127.0.0.0/8"])
fetcher = LinkTitleFetcher.new(http: http, validator: any_url)
fetched = servers.transform_values do |server|
  result = fetcher.fetch_title("http://127.0.0.1:#{server.addr[1]}/")
  result[:title] || result[:error]
rescue LoadError => e
  e.message
end

puts JSON.generate(
  fetched: fetched,
  write_tmp: attempt { Tempfile.create("sandbox_test", "/tmp") { nil } },
  reach_postgres: attempt { UNIXSocket.new(Sandbox::POSTGRES_SOCKET).close },
  read_passwd: attempt { File.read("/etc/passwd") },
  listen: attempt { TCPServer.new("127.0.0.1", 0).close },
  run_program: attempt { system("/bin/sh", "-c", "true", exception: true) },
  fork: attempt { Process.wait(fork { exit! }) }
)
