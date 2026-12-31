# frozen_string_literal: true

require "json"
require "socket"

class JsonClient
  MAX_REPLY = 1024 * 1024

  class Error < StandardError; end

  def initialize(path, timeout:)
    @path = path
    @timeout = timeout
  end

  def call(**request)
    UNIXSocket.open(@path) do |socket|
      socket.timeout = @timeout
      socket.puts(JSON.generate(request))
      reply = JSON.parse(socket.gets("\n", MAX_REPLY).to_s, symbolize_names: true)
      raise Error, "Not an object" unless reply.is_a?(Hash)

      reply
    end
  rescue SystemCallError, IO::TimeoutError, JSON::ParserError => e
    raise Error, "#{e.class}: #{e.message}"
  end
end
