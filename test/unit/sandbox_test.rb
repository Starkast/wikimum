# frozen_string_literal: true

require "etc"
require "json"
require "tempfile"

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

  def test_can_be_turned_off_to_find_problems
    ClimateControl.modify(SANDBOX: "off") do
      refute Sandbox.confine_web
    end
  end
end
