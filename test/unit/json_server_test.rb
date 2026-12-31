# frozen_string_literal: true

require "stringio"
require "tmpdir"

require_relative "../test_helper"
require_relative "../../lib/services/json_client"
require_relative "../../lib/services/json_server"
require_relative "../../lib/services/logfmt_logger"

class JsonServerTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir
    @path = File.join(@dir, "test.sock")
    @log = StringIO.new
  end

  def teardown
    stop
    FileUtils.remove_entry(@dir)
  end

  def serve(threads: 2, **options, &handler)
    @server = JsonServer.new(@path, log: LogfmtLogger.new(@log), threads: threads, **options, &handler)
    @server.listen
    @running = Thread.new { @server.run }
  end

  def stop
    @server&.stop
    assert @running.join(5), "didn't stop" if @running
  end

  def ask(timeout: 5, **request)
    JsonClient.new(@path, timeout: timeout).call(**request)
  end

  def raw(line)
    UNIXSocket.open(@path) do |socket|
      socket.write(line)
      socket.close_write
      socket.read
    end
  end

  def test_answers
    serve { |request| { doubled: request[:text] * 2 } }

    assert_equal({ doubled: "åå" }, ask(text: "å"))
    assert_equal({ doubled: "a\na\n" }, ask(text: "a\n"))
  end

  def test_only_the_owner_and_group_can_connect
    serve { {} }

    assert_equal 0o660, File.stat(@path).mode & 0o777
  end

  def test_answers_the_allowed_user
    serve(allowed_uid: Process.euid) { { ok: true } }

    assert_equal({ ok: true }, ask)
  end

  def test_does_not_listen_to_other_users
    asked = false
    serve(allowed_uid: Process.euid + 1) { asked = true }

    assert_raises(JsonClient::Error) { ask }
    stop
    refute asked
    assert_match(/at=warn class=JsonServer method="allowed\?" uid=#{Process.euid} error="Not allowed"/, @log.string)
  end

  def test_replaces_the_socket_of_one_that_crashed
    UNIXServer.new(@path).close
    serve { { ok: true } }

    assert_equal({ ok: true }, ask)
  end

  def test_leaves_the_socket_of_a_running_one
    serve { { ok: true } }

    assert_raises(RuntimeError) { JsonServer.new(@path, log: LogfmtLogger.new(@log)).listen }
    assert_equal({ ok: true }, ask)
  end

  def test_survives_bad_requests
    serve { { ok: true } }

    ["nope\n", "[]\n", "\xFF\n", "\n", "{\"a\":"].each do |line|
      assert_equal %({"error":"Bad request"}\n), raw(line), line[0, 20]
    end
    assert_empty raw("")
    begin
      refute_equal({ ok: true }, ask(text: "x" * JsonServer::MAX_REQUEST))
    rescue JsonClient::Error
      nil
    end
    assert_equal({ ok: true }, ask)
  end

  def test_errors_are_logged_but_not_told
    serve { raise "secret" }

    assert_equal({ error: "Internal error" }, ask)
    stop
    assert_match(/at=error class=JsonServer method=reply_to error=RuntimeError message=secret backtrace=/, @log.string)
  end

  def test_survives_replies_that_are_not_json
    serve(threads: 1) { |request| { text: request[:fail] ? "\xFF" : "ok" } }

    assert_equal({ error: "Internal error" }, ask(fail: true))
    assert_equal({ text: "ok" }, ask)
  end

  def test_survives_load_errors
    serve(threads: 1) { |request| request[:fail] ? raise(LoadError, "can't map") : { ok: true } }

    assert_equal({ error: "Internal error" }, ask(fail: true))
    assert_equal({ ok: true }, ask)
  end

  def test_survives_clients_that_leave
    entered = Queue.new
    leave = Queue.new
    serve(threads: 1) do |request|
      entered << true
      leave.pop if request[:wait]
      { text: "x" * 1_000_000 }
    end

    UNIXSocket.open(@path) do |socket|
      socket.puts({ wait: true }.to_json)
      entered.pop
    end
    leave << true

    assert_equal 1_000_000, ask[:text].size
  end

  def test_requests_wait_for_a_free_thread
    running = 0
    most = 0
    lock = Mutex.new
    serve(threads: 2) do
      lock.synchronize { most = [most, running += 1].max }
      sleep 0.05
      lock.synchronize { running -= 1 }
      { ok: true }
    end

    replies = Array.new(10) { Thread.new { ask } }.map(&:value)

    assert_equal [{ ok: true }], replies.uniq
    assert_equal 2, most
  end

  def test_finishes_requests_before_stopping
    entered = Queue.new
    serve do
      entered << true
      sleep 0.2
      { ok: true }
    end
    reply = Thread.new { ask }
    entered.pop

    stop

    assert_equal({ ok: true }, reply.value)
    assert_raises(JsonClient::Error) { ask }
  end

  def test_client_errors
    serve { |request| request[:reply] || sleep(0.5) }

    assert_match(/Timeout/, assert_raises(JsonClient::Error) { ask(timeout: 0.1) }.message)
    assert_raises(JsonClient::Error) { ask(reply: [1]) }
    assert_match(/ENOENT/, assert_raises(JsonClient::Error) { JsonClient.new("/nope", timeout: 1).call }.message)
  end
end
