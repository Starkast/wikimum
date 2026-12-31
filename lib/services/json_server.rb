# frozen_string_literal: true

require "json"
require "socket"

class JsonServer
  MAX_REQUEST = 16 * 1024
  READ_TIMEOUT = 5
  STOP_TIMEOUT = 15

  def initialize(path, log:, threads: 8, allowed_uid: nil, &handler)
    @path = path
    @log = log
    @threads = threads
    @allowed_uid = allowed_uid
    @handler = handler
    @stop_reader, @stop_writer = IO.pipe
  end

  def listen
    raise "Something is already listening on #{@path}" if listening?

    File.unlink(@path) if File.socket?(@path)
    @server = UNIXServer.new(@path)
    File.chmod(0o660, @path)
  end

  def run
    workers = Array.new(@threads) { Thread.new { accept_requests } }
    workers.each { |worker| worker.abort_on_exception = true }
    @log.info class: self.class.name, method: __method__, socket: @path, pid: Process.pid
    @stop_reader.read(1)
    @server.close
    deadline = now + STOP_TIMEOUT
    workers.each { |worker| worker.join([deadline - now, 0].max) }
    @log.info class: self.class.name, method: __method__, message: "Stopped"
  end

  def stop
    @stop_writer.write_nonblock("x", exception: false)
  end

  private

  def listening?
    UNIXSocket.new(@path).close
    true
  rescue Errno::ENOENT, Errno::ECONNREFUSED
    false
  end

  def accept_requests
    loop { answer(@server.accept) }
  rescue IOError, Errno::EBADF
    # Stopped
  end

  def answer(socket)
    return unless allowed?(socket)

    socket.timeout = READ_TIMEOUT
    line = socket.gets("\n", MAX_REQUEST)
    return unless line

    socket.puts(reply_to(line))
  rescue SystemCallError, IO::TimeoutError => e
    @log.warn class: self.class.name, method: __method__, error: e.class, message: e.message
  ensure
    socket.close
  end

  def allowed?(socket)
    uid, = socket.getpeereid
    return true if [nil, uid].include?(@allowed_uid)

    @log.warn class: self.class.name, method: __method__, uid: uid, error: "Not allowed"
    false
  end

  def reply_to(line)
    request = parse(line)
    JSON.generate(request ? @handler.call(request) : { error: "Bad request" })
  rescue StandardError, ScriptError => e
    @log.error class: self.class.name, method: __method__, error: e.class, message: e.message,
               backtrace: e.backtrace.first(5).join(" ")
    JSON.generate(error: "Internal error")
  end

  def parse(line)
    request = JSON.parse(line, symbolize_names: true)
    request if request.is_a?(Hash)
  rescue JSON::ParserError
    nil
  end

  def now
    Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end
end
