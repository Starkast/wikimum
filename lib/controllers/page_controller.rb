# frozen_string_literal: true

require "tempfile"

class PageController < BaseController

  MAX_UPLOAD_SIZE = 25 * 1024 * 1024

  MAX_INTEGER = 2**31 - 1
  TEXT_FIELDS = %i(title content description comment).freeze

  before do
    # title[]=x makes an array
    halt 400, "Bad request" unless params.values_at(*TEXT_FIELDS).compact.all?(String)
  end

  helpers do
    # PostgreSQL raises when a number is out of range, instead of finding nothing
    def db_integer(param)
      param.to_i.clamp(0, MAX_INTEGER)
    end

    def slug
      Slug.slugify(params[:slug]) if params[:slug]
    end

    def slug_for_uri
      URI.encode_uri_component(slug)
    end

    def restrict_concealed(page)
      return if starkast?
      return unless page.concealed?

      if logged_in?
        flash[:error] = "Not authorized!"
        redirect safe_back
      else
        not_found_page
      end
    end

    # Set visibility from the form radio; concealed is starkast-only.
    def apply_visibility(page)
      choice = params[:visibility]
      return unless Page::VISIBILITIES.include?(choice)
      return if choice == Page::CONCEALED && !starkast?

      page.visibility = choice
    end

    # Halts the response with 304 before the view renders when the browser's
    # If-None-Match matches. Components of the etag value:
    #
    #   - release commit — a deploy can change how an unchanged page renders
    #     (layout, footer), and nginx revalidates its cached copy with the
    #     etag, so without it a 304 keeps serving the old release's render.
    #   - page.sha1 — content fingerprint, recomputed in Page#before_save.
    #   - concealed flag — keeps concealed and public renders in separate cache entries.
    #   - audience suffix (a/p for logged_in?, s/u for starkast?) — keeps
    #     anonymous, authed-not-starkast, and starkast renders in separate
    #     cache buckets so neither audience can receive another's body back
    #     from a 304.
    #
    # The audience suffix is defence in depth, not the access policy. Two
    # different logged-in users share the same etag but have different
    # `current_user.login` rendered in the layout — they must not be allowed
    # to share a cached body. Authed responses set Cache-Control: private to
    # keep them out of shared caches.
    def etag_for_page(page)
      etag [
        AppMetadata.commit,
        page.sha1,
        page.concealed? ? "c" : "x",
        logged_in? ? "a" : "p",
        starkast? ? "s" : "u",
        flash.keys.any? ? "f" : "n",
      ].join("-")
    end

    # Anonymous views are safe to cache in shared caches (nginx in front of
    # the app, browser): the rendered HTML doesn't include any per-user data
    # in the body. `no-cache` makes the browser revalidate every navigation
    # so the moment a visitor logs in, the next page load sees fresh chrome
    # — revalidation is cheap thanks to the ETag (304 with no body).
    # `s-maxage` controls shared caches (nginx); 10 minutes is the default
    # freshness window before nginx revalidates upstream.
    #
    # Authed views render edit/admin links and the current user, so they
    # must never end up in a shared cache and must not be stored locally
    # either (a browser-bookmarked authed page after logout would otherwise
    # flash admin chrome before re-render).
    def cache_for_audience
      if logged_in? || flash.keys.any?
        cache_control :private, no_store: true
      else
        cache_control :public, :no_cache, s_maxage: 600
      end
    end

    def render_markdown(page)
      content_type "text/markdown", charset: "utf-8"
      PageMarkdown.new(page).to_s
    end

    def not_found_page
      @page = nil
      if @markdown
        cache_for_audience
        content_type "text/markdown", charset: "utf-8"
        halt 404, "# Sidan finns inte\n"
      end
      @page_title = "Sidan finns inte"
      @noindex = true
      cache_for_audience
      halt 404, haml(:not_found)
    end
  end

  get '/' do
    @page = Page
      .select(:id, :slug, :title, :visibility, :revision, :updated_on, :compiled_content, :author_id, :sha1)
      .with_concealed_if(starkast?)
      .eager_graph(:author)
      .order(:id)
      .limit(1)
      .all
      .first || Page.new(title: "Förstasidan")

    if @page.new? && logged_in?
      redirect "new"
    end

    @page_title = @page.title
    cache_for_audience

    # Skipped for the empty-wiki fallback (Page.new has no sha1); that
    # response is cheap to render anyway.
    etag_for_page(@page) unless @page.new?

    @markdown_path = "/#{@page.slug_for_uri}.md" unless @page.new?

    @noindex = true unless @page.crawlable?
    haml :show
  end

  # Before the /:slug catch-all. Disallow-by-default; allow only crawlable pages.
  get '/robots.txt' do
    content_type "text/plain"
    cache_control :public, max_age: 3600

    crawlable = Page
      .select(:slug)
      .where(visibility: Page::CRAWLABLE)
      .order(:slug)
      .all

    lines = ["User-Agent: Claude-User", "Allow: /", "", "User-Agent: *", "Disallow: /"]
    crawlable.each { |page| lines << "Allow: /#{page.slug_for_uri}" }
    lines.join("\n") + "\n"
  end

  get '/list' do
    @page_title = "Innehållsförteckning"
    @page_groups = Page
      .select(:id, :slug, :title, :title_char, :revision, :visibility, :description)
      .order(:title_char, :title)
      .with_concealed_if(starkast?)
      .to_hash_groups(:title_char)
    cache_for_audience
    haml :index
  end

  get '/list.md' do
    pages = Page
      .select(:slug, :title, :description)
      .order(:title_char, :title)
      .with_concealed_if(starkast?)
      .all
    cache_for_audience
    content_type "text/markdown", charset: "utf-8"
    PageMarkdown.list("Innehållsförteckning", pages)
  end

  get '/latest' do
    @page_title = "Senast ändrad"
    @page_groups = Page
      .select(:id, :slug, :title, :revision, :visibility, :comment, :updated_on, :author_id)
      .order(:updated_on).reverse
      .with_concealed_if(starkast?)
      .eager_graph(:author)
      .add_graph_aliases(date: [:pages, :date, Sequel.lit("DATE(updated_on)")])
      .to_hash_groups(:date)
    cache_for_audience
    haml :latest
  end

  get '/search' do
    @page_title = "Sökresultat"
    @noindex = true
    @q = params[:q]
    @pages = Page
      .select(:id, :slug, :title, :visibility, :description)
      .with_concealed_if(starkast?)
      .search(params[:q])
      .all

    case @pages.size
    when 0
      flash.now[:notice] = "Din sökning gav inga träffar"
      haml :search
    when 1
      flash[:confirm] = "Din sökning gav bara denna sida som träff"
      redirect @pages.first.slug_for_uri
    else
      flash.now[:confirm] = "Din sökning gav #{@pages.size} träffar"
      haml :search
    end
  end

  get '/search.md' do
    pages = Page
      .select(:slug, :title, :description)
      .with_concealed_if(starkast?)
      .search(params[:q])
      .all

    content_type "text/markdown", charset: "utf-8"
    PageMarkdown.list("Sökresultat", pages)
  end

  post %r{/new(?:/[^/]+)?} do
    halt 400, "Title needs a letter or digit" if Slug.slugify(params[:title].to_s).empty?

    @page = Page.new
    @page.set_fields(params, %i(title content description comment))
    apply_visibility(@page)
    @page.author = current_user
    @page.save
    redirect "#{@page.slug_for_uri}"
  rescue Sequel::UniqueConstraintViolation
    flash.now[:error] = %(Sidan existerar redan: <a href="/#{@page.slug}">#{@page.slug}</a>)
    haml :new
  end

  get '/new' do
    unless logged_in?
      flash[:error] = "You need to be logged in to create a new page!"
      redirect "/"
    end
    @page_title = "Skapa ny sida"
    @page = Page.new
    haml :new
  end

  get '/new/:slug' do
    unless logged_in?
      flash[:error] = "You need to be logged in to create a new page!"
      redirect "/"
    end
    @page_title = "Skapa ny sida"
    @page = Page.new(title: slug)
    flash.now[:notice] = "Det finns ingen sida för #{slug}, du får skapa den!"
    haml :new
  end

  post '/link-title' do
    url = params[:url].to_s
    halt 400, "Missing URL" if url.empty?
    halt 400, "Invalid URL" unless UrlValidator.safe?(url)

    content_type :json

    fetcher = App.link_title_fetcher
    result = fetcher.fetch_title(url)

    { url: url, title: result[:title], error: result[:error] }.compact.to_json
  end

  get '/:slug/edit' do
    unless logged_in?
      flash[:error] = "Not authorized to edit!"
      redirect "/#{slug_for_uri}"
    end
    @page = Page.with_slug(slug).first
    redirect "new/#{slug_for_uri}" unless @page
    @page_title = "Ändrar #{@page.title}"
    restrict_concealed(@page)
    @edit_mode = true
    haml :edit
  end

  post '/:slug/preview' do
    @page = Page.new
    @page.set_fields(params, %i(title content))
    @page_title = "Förhandsvisar #{@page.title}"
    @page.compiled_content = Markup.to_html(@page.content)
    haml :preview, layout: false
  end

  get '/:slug/uploads/:id/:filename?' do |_, id, _|
    upload = Upload[db_integer(id)]
    halt 404, "Upload not found" unless upload
    halt 404, "Upload not found" unless upload.page.slug.downcase == slug
    halt 404, "Upload not found" if upload.page.concealed? && !starkast?

    # uploads to concealed pages should only be cached in a private cache,
    # such as a user's browser, not in shared caches like CDNs
    cache_directive = upload.page.concealed? ? :private : :public

    cache_control cache_directive, max_age: 31536000
    content_type upload.media_type
    headers "Content-Security-Policy" => "sandbox"
    attachment upload.filename unless upload.inline?

    upload.data
  end

  get '/:slug/uploads' do
    halt 401, "Not authorized" unless logged_in?

    page = Page.with_slug(slug).first
    halt 404, "Page not found" unless page
    restrict_concealed(page)

    content_type :json
    page.uploads.map { |u| { id: u.id, filename: u.filename, path: u.path, markdown: u.markdown_reference, image: u.image? } }.to_json
  end

  post '/:slug/uploads' do
    halt 401, "Not authorized" unless logged_in?

    page = Page.with_slug(slug).first
    halt 404, "Page not found" unless page
    restrict_concealed(page)

    file = params[:file]
    halt 400, "No file provided" unless file.is_a?(Hash) && file[:tempfile].is_a?(Tempfile)
    halt 413, "File too large" if file[:tempfile].size > MAX_UPLOAD_SIZE

    upload = Upload.new(
      page: page,
      author: current_user,
      filename: file[:filename],
      content_type: file[:type] || "application/octet-stream",
      data: Sequel.blob(file[:tempfile].read)
    )
    upload.save

    content_type :json
    { id: upload.id, filename: upload.filename, path: upload.path, markdown: upload.markdown_reference, image: upload.image? }.to_json
  end

  delete '/:slug/uploads/:id' do |_, id|
    halt 401, "Not authorized" unless logged_in?

    upload = Upload[db_integer(id)]
    halt 404, "Upload not found" unless upload
    halt 404, "Upload not found" unless upload.page.slug.downcase == slug
    restrict_concealed(upload.page)

    upload.destroy

    content_type :json
    { success: true }.to_json
  end

  get '/:slug/sha1' do
    halt 401, "Not authorized" unless logged_in?

    page = Page.select(:id, :visibility, :sha1).with_slug(slug).first
    halt 404, "Page not found" unless page
    cache_control :private, no_store: true
    halt 403, "Forbidden" if page.concealed? && !starkast?

    content_type :text
    page.sha1
  end

  get '/:slug/bots' do
    halt 401, "Not authorized" unless logged_in?

    @page = Page.with_slug(slug).first
    not_found_page unless @page
    restrict_concealed(@page)

    @page_title = "Botar för #{@page.title}"
    haml :bots
  end

  post '/:slug/bots' do
    name = params[:name].to_s.strip
    halt 400, "Missing name" if name.empty?

    # Serialize grants with changes to page visibility.
    @credential, @enrollment_token = Page.db.transaction do
      @page = Page.with_slug(slug).for_update.first
      not_found_page unless @page
      restrict_concealed(@page)
      BotCredential.issue(page: @page, owner: current_user, name: name, owner_starkast: !!starkast?)
    end
    @page_title = "Botar för #{@page.title}"
    cache_control :private, no_store: true
    haml :bots
  end

  post '/:slug/bots/:id/revoke' do |_, id|
    page = Page.with_slug(slug).first
    not_found_page unless page
    restrict_concealed(page)
    credential = page.bot_credentials_dataset.first(id: db_integer(id))
    halt 404, "Bot not found" unless credential
    halt 403, "Forbidden" unless starkast? || credential.bot.owner_id == current_user.id

    credential.revoke!
    redirect "/#{page.slug_for_uri}/bots"
  end

  get '/:slug.md' do
    @markdown = true
    @page = Page
      .select(:id, :slug, :title, :description, :visibility, :revision, :updated_on, :content, :sha1)
      .with_slug(slug)
      .first
    not_found_page unless @page
    restrict_concealed(@page)
    cache_for_audience
    etag_for_page(@page)
    render_markdown(@page)
  end

  get '/:slug/' do
    redirect "/#{slug_for_uri}"
  end

  get '/:slug' do
    if params[:slug].include?(" ")
      redirect "/#{slug_for_uri}", 301
    end
    @page = Page
      .select(:id, :slug, :title, :visibility, :revision, :updated_on, :compiled_content, :author_id, :sha1)
      .eager_graph(:author)
      .with_slug(slug)
      .limit(1)
      .all
      .first
    unless @page
      if logged_in?
        redirect "new/#{slug_for_uri}"
      else
        not_found_page
      end
    end
    @page_title = @page.title
    restrict_concealed(@page)
    cache_for_audience
    etag_for_page(@page)
    @noindex = true unless @page.crawlable?
    @markdown_path = "/#{slug_for_uri}.md"
    haml :show
  end

  get '/:slug/:revision.md' do |_, revision|
    @markdown = true
    @page = Revision.with_slug(slug).where(revision: db_integer(revision)).first
    not_found_page unless @page
    restrict_concealed(@page)
    cache_for_audience
    render_markdown(@page)
  end

  get '/:slug/:revision' do |_, revision|
    @page = Revision.with_slug(slug).where(revision: db_integer(revision)).first
    unless @page
      if logged_in?
        redirect "#{slug_for_uri}"
      else
        not_found_page
      end
    end
    @page_title = "#{@page.title} (#{revision})"
    restrict_concealed(@page)
    cache_for_audience
    @noindex = true
    @markdown_path = "/#{slug_for_uri}/#{@page.revision}.md"
    haml :show
  end

  post '/:slug' do
    halt 400, "Missing title" if params[:title].to_s.empty?

    page = Page.with_slug(slug).first
    not_found_page unless page
    saved = Page.db.transaction do
      page.lock!
      restrict_concealed(page)
      next false unless params[:sha1] == page.sha1

      page.revise!
      page.set_fields(params, %i(title content description comment))
      apply_visibility(page)
      page.author = current_user
      page.save
    end

    unless saved
      @page = page
      @saved_fields = page.values.slice(:title, :content, :description, :visibility).to_json
      @page.set_fields(params, %i(title content description comment))
      apply_visibility(@page)
      @page.compiled_content = Markup.to_html(@page.content)
      @page_title = "Ändrar #{@page.title}"
      @edit_mode = true
      flash.now[:error] = %(Sidan har ändrats sedan du började redigera, jämför med <a href="/#{page.slug_for_uri}" target="_blank">senaste versionen</a> och spara igen.)
      halt 409, haml(:edit)
    end

    redirect "#{page.slug_for_uri}"
  end
end
