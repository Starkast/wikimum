# frozen_string_literal: true

require "stringio"
require "tmpdir"

require_relative "../test_helper"
require_relative "../../lib/services/json_client"
require_relative "../../lib/services/link_title_client"
require_relative "../../lib/services/logfmt_logger"

class LinkTitleClientTest < Minitest::Test
  URL = "https://example.com"

  def fetch_title(reply)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "fetch.sock")
      server = UNIXServer.new(path)
      answering = Thread.new do
        socket = server.accept
        @request = JSON.parse(socket.gets)
        socket.write(reply)
        socket.close
      end

      result = client(path).fetch_title(URL)
      answering.join
      result
    ensure
      server&.close
    end
  end

  def client(path)
    @log = StringIO.new
    LinkTitleClient.new(path, log: LogfmtLogger.new(@log))
  end

  def test_title
    assert_equal({ url: URL, title: "Smörgås" }, fetch_title(%({"url":"https://evil.example","title":"Smörgås"}\n)))
    assert_equal({ "url" => URL }, @request)
  end

  def test_error
    assert_equal({ url: URL, error: "No title found" }, fetch_title(%({"error":"No title found"}\n)))
  end

  def test_only_strings_get_through
    assert_equal({ url: URL, title: %({a: 1}), error: "2" }, fetch_title(%({"title":{"a":1},"error":2,"x":3}\n)))
  end

  def test_text_is_always_utf8
    assert_equal({ url: URL, title: "a\uFFFD" }, fetch_title(%({"title":"a\xFF"}\n)))
  end

  def test_nonsense
    ["", "\n", "nope\n", "[]\n", "\xFF\n", %({"title":"cut)].each do |reply|
      assert_equal({ url: URL, error: "Can't fetch titles right now" }, fetch_title(reply), reply)
      assert_match(/at=error class=LinkTitleClient method=fetch_title url=#{URL} error=/, @log.string)
    end
  end

  def test_not_running
    assert_equal "Can't fetch titles right now", client("/nonexistent/fetch.sock").fetch_title(URL)[:error]
    assert_match(/ENOENT/, @log.string)
  end
end
