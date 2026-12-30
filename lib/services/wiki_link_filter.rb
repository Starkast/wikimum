# frozen_string_literal: true

require 'html-pipeline'
require 'uri'

class WikiLinkFilter < HTMLPipeline::NodeFilter
  WIKI_LINK_REGEXP = /\[\[(?<link>[\d\w\sÅÄÖåäö.:-]{1,35})\]\]/i.freeze
  SELECTOR = Selma::Selector.new(match_text_within: "*", ignore_text_within: %w[a code pre])

  def selector
    SELECTOR
  end

  def handle_text_chunk(text)
    content = text.to_s
    html = content.gsub(WIKI_LINK_REGEXP) do
      link = $~[:link]
      %(<a href="/#{link.gsub(/[^\w.:-]/) { URI.encode_uri_component(_1) }}">#{link}</a>)
    end

    text.replace(html, as: :html) unless html == content
  end
end
