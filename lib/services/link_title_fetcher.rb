# frozen_string_literal: true

require 'httpx'
require 'cgi/escape'
require 'timeout'

class LinkTitleFetcher
  MAX_BYTES = 512 * 1024
  TIMEOUT = 3
  TOTAL_TIMEOUT = 10
  MAX_REDIRECTS = 3

  TITLE_PATTERN = %r{<title[^>]*>([^<]+)</title>}i

  # Ruby loads encodings when they're first used, which fails once confined
  def self.preload
    new.http
    Encoding.name_list.each { |name| Encoding.find(name) }
    Encoding::Converter.new(Encoding::Windows_1252, Encoding::UTF_8)
  end

  def initialize(http: nil, log: nil, validator: UrlValidator, timeout: TOTAL_TIMEOUT)
    @http = http
    @log = log
    @validator = validator
    @timeout = timeout
  end

  def http
    @http || HTTPX.plugin(:stream)
                  .plugin(:ssrf_filter)
                  .with(timeout: { connect_timeout: TIMEOUT, operation_timeout: TIMEOUT })
  end

  def log
    @log || App.log
  end

  def fetch_title(url)
    Timeout.timeout(@timeout, nil, "Took more than #{@timeout} seconds") { fetch(url) }
  rescue StandardError => e
    log.error class: self.class.name, method: __method__, url: url, error: e.class, message: e.message
    { url: url, error: e.message.dup.force_encoding(Encoding::UTF_8).scrub }
  end

  private

  def fetch(url)
    unless @validator.safe?(url)
      log.warn class: self.class.name, method: __method__, url: url, error: "Invalid URL"
      return { url: url, error: "Invalid URL" }
    end

    current_url = url
    redirects = 0

    loop do
      response = http.get(current_url, stream: true)

      if redirect?(response.status)
        redirects += 1
        return { url: url, error: "Too many redirects" } if redirects > MAX_REDIRECTS

        location = response.headers["location"]
        return { url: url, error: "Missing redirect location" } unless location

        current_url = resolve_redirect(current_url, location)
        unless @validator.safe?(current_url)
          log.warn class: self.class.name, method: __method__, url: url, redirect: current_url, error: "Redirect blocked"
          return { url: url, error: "Redirect to blocked URL" }
        end
        next
      end

      return extract_title(url, response)
    end
  end

  def redirect?(status)
    [301, 302, 303, 307, 308].include?(status)
  end

  def resolve_redirect(base_url, location)
    URI.join(base_url, location).to_s
  end

  def extract_title(original_url, response)
    buffer = "".b
    response.each do |chunk|
      buffer << chunk
      if (match = buffer.match(TITLE_PATTERN))
        title = decode_entities(to_utf8(match[1])).strip
        log.info class: self.class.name, method: __method__, url: original_url, bytes: buffer.bytesize, title: title
        return { url: original_url, title: title }
      end
      break if buffer.bytesize >= MAX_BYTES
    end
    log.warn class: self.class.name, method: __method__, url: original_url, bytes: buffer.bytesize, error: "No title found"
    { url: original_url, error: "No title found" }
  end

  # Pages that aren't UTF-8 are most likely Windows-1252, a superset of
  # ISO-8859-1. Browsers guess the same.
  def to_utf8(bytes)
    text = bytes.dup.force_encoding(Encoding::UTF_8)
    return text if text.valid_encoding?

    bytes.encode(Encoding::UTF_8, Encoding::Windows_1252, undef: :replace)
  end

  def decode_entities(text)
    CGI.unescapeHTML(text)
  end
end
