# frozen_string_literal: true

class LinkTitleClient
  TIMEOUT = 20

  def initialize(path, log: nil)
    @client = JsonClient.new(path, timeout: TIMEOUT)
    @log = log
  end

  def fetch_title(url)
    reply = @client.call(url: url)

    { url: url, title: reply[:title]&.to_s&.scrub, error: reply[:error]&.to_s&.scrub }.compact
  rescue JsonClient::Error => e
    log.error class: self.class.name, method: __method__, url: url, error: e.message
    { url: url, error: "Can't fetch titles right now" }
  end

  private

  def log
    @log || App.log
  end
end
