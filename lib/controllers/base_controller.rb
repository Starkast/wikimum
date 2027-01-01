# frozen_string_literal: true

require 'rack-flash'
require 'rack/protection'
require 'uri'
require 'sinatra/haml_helpers'
require 'sinatra/reloader'
require 'tilt/haml'

class BaseController < Sinatra::Base
  set :views, -> { "views/#{self.name.downcase.sub('controller', '')}" }
  set :dump_errors, false # ErrorLog does it
  set :haml, layout: :'/../layout', format: :html5, escape_html: true

  CSRF = Rack::Protection::AuthenticityToken.new(nil)

  use Rack::Flash

  helpers Sinatra::HamlHelpers

  configure :development do
    register Sinatra::Reloader
  end

  error(BadRequest::ERRORS) { halt 400, "Bad request" }

  before do
    # Snapshot whether the request *arrived* with a populated session so the
    # after-filter can tell anonymous-throughout (skip the cookie, lets nginx
    # cache) apart from emptied-this-request, e.g. by logging out (must delete
    # the browser's cookie).
    @session_had_real_data_on_entry = session_has_real_data?
  end

  before do
    # Route params are not extracted yet, so check the path itself
    path = Rack::Utils.unescape_path(request.path_info).dup.force_encoding(Encoding::UTF_8)
    halt 400, "Bad request" unless StorableText.all?([path, params])

    session.clear if session[:login] && !logged_in?

    prevent_unauthorized_modifications

    # Initialize instance variables
    @q          = nil
    @page       = nil
    @page_title = nil
    @markdown   = nil
    @markdown_path = nil
  end

  # Don't write a session cookie back when there's nothing to persist.
  # The layout reads `session[:user_id]` via `logged_in?` on every render,
  # which marks the session as "loaded" and would otherwise make rack-session
  # write a fresh Set-Cookie for every anonymous response. Set-Cookie blocks
  # nginx from caching the response, and there's nothing useful in the
  # cookie when the session hash is empty anyway.
  # Keys that rack-session and Rack::Flash put in the session even when no
  # user data exists:
  #   - "session_id": Sinatra/rack-session inserts this on first access.
  #   - "__FLASH__":  Rack::Flash seeds an empty Hash on every request.
  # Treat a session containing only these (and an empty __FLASH__) as empty.
  SESSION_NOISE_KEYS = %w[session_id __FLASH__].freeze

  def session_has_real_data?
    data = session.to_hash.reject { |k, _| SESSION_NOISE_KEYS.include?(k.to_s) }
    return true unless data.empty?
    flash = session["__FLASH__"]
    flash.is_a?(Hash) && flash.any?
  end

  after do
    session_options = request.env["rack.session.options"]
    next unless session_options

    if session_has_real_data?
      cache_control :private, no_store: true unless response["Cache-Control"]
      next
    end

    if @session_had_real_data_on_entry
      # rack-session would still write a fresh signed `wikimum_session=<empty>`
      # cookie on the way out, which keeps tripping
      # `proxy_cache_bypass $cookie_wikimum_session` in nginx for every
      # subsequent anonymous request (X-Cache-Status: BYPASS) until the cookie
      # expires. Tell rack-session to skip the commit and write an explicit
      # deletion cookie instead, so the browser actually drops it and
      # post-logout requests can HIT the page cache.
      session_options[:drop] = true
      response.delete_cookie('wikimum_session', path: '/')
    else
      session_options[:skip] = true
    end
  end

  helpers do
    def logged_in?
      !current_user.nil?
    end

    def current_user
      @current_user ||= User.in_session(session[:user_id], session[:authenticated_at])
    end

    def csrf_token
      Rack::Protection::AuthenticityToken.token(session)
    end

    # Only follow the Referer when it points at our own host, never off-site.
    def safe_back
      referrer = request.referrer
      return "/" unless referrer && URI.parse(referrer).host == request.host
      referrer
    rescue URI::InvalidURIError
      "/"
    end

    def prevent_unauthorized_modifications
      return if request.get? || request.head?

      unless logged_in?
        flash[:error] = "Not authorized!"

        redirect safe_back
      end

      halt 403, "Forbidden" unless CSRF.accepts?(request.env)
    end
  end
end
