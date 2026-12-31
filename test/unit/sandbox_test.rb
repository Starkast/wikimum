# frozen_string_literal: true

require "etc"
require "json"
require "socket"
require "tempfile"
require "tmpdir"

require_relative "../test_helper"
require_relative "../../lib/app"
require_relative "../../lib/services/logfmt_logger"
require_relative "../../lib/services/sandbox"

class SandboxTest < Minitest::Test
  OPENBSD = RUBY_PLATFORM.include?("openbsd")

  # There's no way out of the sandbox, so enter it in a child process
  def in_sandbox
    reader, writer = IO.pipe
    pid = fork do
      reader.close
      Sandbox.confine_web
      writer.write(JSON.generate(yield))
      writer.close
      exit!
    end
    writer.close
    JSON.parse(reader.read)
  ensure
    reader.close
    Process.wait(pid)
  end

  def attempt
    yield
    "allowed"
  rescue SystemCallError => e
    e.class.name
  end

  def test_other_systems_run_unconfined
    skip "OpenBSD has a sandbox" if OPENBSD

    refute Sandbox.confine_web
    assert File.readable?("/etc/passwd")
  end

  def test_only_what_the_app_needs_is_reachable
    skip "Needs OpenBSD" unless OPENBSD

    results = in_sandbox do
      {
        read_app: attempt { File.read(File.join(Sandbox::ROOT, "config.ru")) },
        write_tmp: attempt { Tempfile.create { _1.write("x") } },
        find_user: attempt { Etc.getpwuid.name },
        write_app: attempt { File.write(File.join(Sandbox::ROOT, "config.ru"), "") },
        read_system: attempt { File.read("/etc/passwd") },
        run_program: attempt { system("/bin/sh", "-c", "true", exception: true) },
        fork: attempt { Process.wait(fork { exit! }) },
      }
    end

    assert_equal(
      {
        "read_app" => "allowed",
        "write_tmp" => "allowed",
        "find_user" => "allowed",
        "write_app" => "Errno::EACCES",
        "read_system" => "Errno::ENOENT",
        "run_program" => "Errno::ENOSYS",
        "fork" => "Errno::ENOSYS",
      },
      results
    )
  end

  def test_web_reaches_the_fetch_socket_even_after_a_restart
    Dir.mktmpdir("fetch", "/var/tmp") do |dir|
      path = File.join(dir, "fetch.sock")
      connect = -> { attempt { UNIXSocket.new(path).close } }

      ClimateControl.modify(FETCH_SOCKET: path) do
        started, start = IO.pipe
        confined, enter = IO.pipe
        listening = Thread.new do
          confined.read(1)
          2.times do
            server = UNIXServer.new(path)
            start.write("x")
            server.accept.close
            server.close
            File.unlink(path)
          end
        end

        results = in_sandbox do
          enter.write("x")
          Array.new(2) { started.read(1) && connect.call }
        end

        listening.join
        assert_equal %w[allowed allowed], results
      end
    end
  end

  def test_web_starts_without_the_fetch_directory
    ClimateControl.modify(FETCH_SOCKET: "/nonexistent/fetch.sock") do
      assert_equal "Errno::ENOENT", in_sandbox { attempt { UNIXSocket.new("/nonexistent/fetch.sock") } }
    end
  end

  # A new process, this one has loaded more than a web worker has
  def test_web_loads_no_extensions_once_confined
    output = IO.popen([RbConfig.ruby, "-W0", File.join(__dir__, "../support/web_sandbox.rb")], &:read)

    assert_equal(
      { "markup" => "<p><em>Hej</em></p>", "yaml" => 200, "form" => 303, "yjit" => false, "loaded" => [] },
      JSON.parse(output.lines.last)
    )
  end

  # A new process, this one can have loaded what fetch loads too late
  def test_fetch_reaches_even_less
    output = IO.popen([RbConfig.ruby, "-W0", File.join(__dir__, "../support/fetch_sandbox.rb")], &:read)

    results = JSON.parse(output.lines.last)
    fetched = results.delete("fetched")

    fetched.each { |name, title| assert_equal "Smörgås", title, name }
    assert_equal(
      {
        "write_tmp" => "Errno::ENOSYS",
        "reach_postgres" => "Errno::ENOENT",
        "read_passwd" => "Errno::ENOENT",
        "listen" => "allowed",
        "run_program" => "Errno::ENOSYS",
        "fork" => "Errno::ENOSYS",
      },
      results
    ) if OPENBSD
  end

  def test_can_be_turned_off_to_find_problems
    ClimateControl.modify(SANDBOX: "off") do
      refute Sandbox.confine_web
    end
  end
end
