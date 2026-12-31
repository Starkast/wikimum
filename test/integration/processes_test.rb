# frozen_string_literal: true

require "socket"
require "timeout"
require "tmpdir"

require_relative "../test_helper"
require_relative "../integration_test_helper"

class ProcessesTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir
    @sockets = { "FETCH_SOCKET" => File.join(@dir, "fetch.sock"), "API_SOCKET" => File.join(@dir, "api.sock") }
    @log = File.join(@dir, "log")
  end

  def teardown
    Process.kill(:KILL, -@pid) if @pid
  rescue Errno::ESRCH, Errno::EPERM
    nil
  ensure
    FileUtils.remove_entry(@dir)
  end

  # In a process group of its own, to find everything it started
  def start(*command, wait_for:, env: {})
    @pid = Process.spawn({ **@sockets, **env }, *command, %i[out err] => @log, pgroup: true)
    Timeout.timeout(20) { sleep 0.05 until wait_for.all? { File.read(@log).match?(_1) } }
  end

  def stop(signal)
    Process.kill(signal, @pid)
    Timeout.timeout(20) { Process.wait2(@pid).last }
  end

  def assert_nothing_left
    left = `ps -axo pid=,pgid=,command=`.lines.select { |line| line.split[1].to_i == @pid }

    assert_empty left, File.read(@log)
  end

  def test_services_stop
    %w[bin/fetch bin/api].product(%i[TERM INT]).each do |service, signal|
      start(RbConfig.ruby, service, wait_for: [/method=run socket/])

      assert_predicate stop(signal), :success?
      assert_nothing_left
      File.truncate(@log, 0)
    end
  end

  def test_services_stop_with_an_idle_client
    start(RbConfig.ruby, "bin/fetch", wait_for: [/method=run socket/])
    client = UNIXSocket.new(@sockets["FETCH_SOCKET"])

    assert_predicate stop(:TERM), :success?
    assert_nothing_left
  ensure
    client&.close
  end

  def test_only_one_fetch_runs
    start(RbConfig.ruby, "bin/fetch", wait_for: [/method=run socket/])

    refute system(@sockets, RbConfig.ruby, "bin/fetch", %i[out err] => File::NULL)
    stop(:TERM)
    assert_nothing_left
  end

  def test_start_stops_everything
    port = TCPServer.open("127.0.0.1", 0) { |server| server.addr[1] }
    start("bin/start", wait_for: [/method=run socket=\S+fetch/, /method=run socket=\S+api/, /Listening on/], env: { "PORT" => port.to_s })

    stop(:TERM)
    assert_nothing_left
  end
end
