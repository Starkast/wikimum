# frozen_string_literal: true

# Confines itself like a web worker and prints what it can still do, for SandboxTest

ENV["RACK_ENV"] = "production"
ENV["SESSION_SECRET"] = "x" * 64

require "bundler/setup"
require "json"
require "rack/builder"
require "rack/mock"

app = Rack::Builder.parse_file(File.expand_path("../../config.ru", __dir__))
Sandbox.confine_web

extensions = -> { $LOADED_FEATURES.grep(/\.(so|bundle)\z/) }
loaded = extensions.call

form = <<~FORM.gsub("\n", "\r\n")
  --x
  Content-Disposition: form-data; name="a"; filename*=shift_jis''%82%A0

  a
  --x
  Content-Disposition: form-data; name="b"
  Content-Type: text/plain; charset=ISO-2022-JP

  b
  --x--
FORM

request = Rack::MockRequest.new(app)

puts JSON.generate(
  markup: Markup.to_html("*Hej*").strip,
  yaml: request.get("https://localhost/list.md").status,
  form: request.post("https://localhost/x", input: form, "CONTENT_TYPE" => "multipart/form-data; boundary=x").status,
  yjit: defined?(RubyVM::YJIT) ? RubyVM::YJIT.enabled? : false,
  loaded: extensions.call - loaded
)
