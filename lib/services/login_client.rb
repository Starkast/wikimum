# frozen_string_literal: true

class LoginClient
  TIMEOUT = 45

  class Error < StandardError; end

  def initialize(path)
    @client = JsonClient.new(path, timeout: TIMEOUT)
  end

  # Returns GitHub's user and whether it's a member of Starkast
  def identify(code)
    reply = @client.call(code: code)
    raise Error, reply[:error] if reply[:error]

    [reply.fetch(:user), reply.fetch(:starkast) == true]
  end
end
