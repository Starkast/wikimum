# frozen_string_literal: true

require 'sinatra/base'
require 'sequel'
require 'zeitwerk'

require_relative '../lib/app'

loader = Zeitwerk::Loader.new
loader.push_dir(File.expand_path('../lib', __dir__))
# prefer not to have these directories as namespaces
# https://github.com/fxn/zeitwerk#collapsing-directories
loader.collapse(File.expand_path('../lib/services', __dir__))
loader.collapse(File.expand_path('../lib/models', __dir__))
loader.collapse(File.expand_path('../lib/controllers', __dir__))
# What the web workers don't use
%w[
  broken_app maintenance_mode_app
  services/authorized_user services/dependency_report services/github_login
  services/json_server services/link_title_fetcher services/request_log services/url_validator
].each { |file| loader.do_not_eager_load(File.expand_path("../lib/#{file}.rb", __dir__)) }
loader.enable_reloading if App.development?
loader.setup

# https://starkast.wiki/ruby_homebrew_postgres
# https://github.com/ged/ruby-pg/issues/311#issuecomment-1609970533
ENV["PGGSSENCMODE"] = "disable" if App.macos?

DB = Sequel.connect(
  ENV.fetch('DATABASE_URL', 'postgres://localhost/wikimum'),
  max_connections: App.max_threads
)

# https://github.com/Starkast/wikimum/issues/412
# https://sequel.jeremyevans.net/rdoc-plugins/files/lib/sequel/extensions/connection_validator_rb.html
DB.extension(:connection_validator)
DB.pool.connection_validation_timeout = 60 * 5

if App.development?
  require 'logger'
  DB.logger = Logger.new($stdout)

  # Enable filtered warnings
  require_relative 'filtered_warnings'
end

App.db = DB

# What's loaded when it's first used, which fails once the web workers are confined
loader.eager_load
Markup.to_html("*")
