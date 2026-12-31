# frozen_string_literal: true

require 'addressable/uri'

module Authorize
  module_function

  REDIRECT_URI_BASE_PATH = %q(/authorize/callback).freeze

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
