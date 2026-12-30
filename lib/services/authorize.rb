# frozen_string_literal: true

require 'addressable/uri'
require 'httpx'
require 'json'

module Authorize
  module_function

  GITHUB_OAUTH_TOKEN_URL = %q(https://github.com/login/oauth/access_token).freeze
  REDIRECT_URI_BASE_PATH = %q(/authorize/callback).freeze

  def access_token(code)
    response = HTTPX.with(headers: { "accept" => "application/json" })
                    .post(GITHUB_OAUTH_TOKEN_URL,
                          form: {
                            client_id:     ENV.fetch('GITHUB_BASIC_CLIENT_ID'),
                            client_secret: ENV.fetch('GITHUB_BASIC_SECRET_ID'),
                            code:          code,
                          })
    response.raise_for_status
    JSON.parse(response.to_s).fetch('access_token')
  end

  def create_or_update_user(user_info)
    user = User.find_or_create(github_id: user_info.fetch(:id))
    user.login = user_info.fetch(:login)
    user.email = user_info.fetch(:email, nil)
    user.last_login = Time.now
    user.save
  end

  def construct_redirect_uri(referrer)
    uri = Addressable::URI.parse(referrer)
    raise Addressable::URI::InvalidURIError, "Missing host" unless uri.host

    # Goes into a query string, where & would start another parameter
    File.join(uri.site, REDIRECT_URI_BASE_PATH, uri.path).gsub("&", "%26")
  end

  def deconstruct_redirect_uri(uri)
    uri = Addressable::URI.parse(uri)
    new_path = uri.path.sub(REDIRECT_URI_BASE_PATH, "")
    File.join(uri.site, new_path)
  end
end
