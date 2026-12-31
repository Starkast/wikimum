# frozen_string_literal: true

require 'httpx'
require 'json'

# Runs in bin/api, the only process with GitHub's secret. HTTPX has the whole
# response in its errors' messages, so those are neither logged nor passed on.
class GithubLogin
  ACCESS_TOKEN_URL = 'https://github.com/login/oauth/access_token'

  class Error < StandardError; end

  def self.preload
    http
  end

  def self.http
    HTTPX.with(timeout: { connect_timeout: 5, request_timeout: 10 }, headers: { "accept" => "application/json" })
  end

  def initialize(log: nil)
    @log = log
  end

  def identify(code)
    user = AuthorizedUser.new(access_token(code))
    starkast = user.starkast?
    log.info class: self.class.name, method: __method__, login: user.login, starkast: starkast
    { user: user.user_info, starkast: starkast }
  rescue Error => e
    log.warn class: self.class.name, method: __method__, error: e.message
    { error: e.message }
  rescue StandardError => e
    error = e.is_a?(HTTPX::HTTPError) ? "#{e.class} #{e.status}" : e.class
    log.error class: self.class.name, method: __method__, error: error, backtrace: e.backtrace.first(5).join(" ")
    { error: "Can't ask GitHub" }
  end

  private

  def access_token(code)
    response = self.class.http.post(ACCESS_TOKEN_URL, form: {
      client_id:     ENV.fetch('GITHUB_BASIC_CLIENT_ID'),
      client_secret: ENV.fetch('GITHUB_BASIC_SECRET_ID'),
      code:          code,
    })
    response.raise_for_status
    reply = JSON.parse(response.to_s)
    # Like bad_verification_code, with status 200
    raise Error, "GitHub refused: #{reply['error']}" if reply['error']

    reply.fetch('access_token')
  end

  def log
    @log || App.log
  end
end
