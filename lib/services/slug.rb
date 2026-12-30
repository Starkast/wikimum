# frozen_string_literal: true

require 'rack/utils'

class Slug

  REGEXP = /[^\d\w\sÅÄÖåäö:-]/i.freeze

  def self.slugify(string)
    slug(unescape(string))
  end

  # A literal % is fine in a title, "100% ull" isn't meant as an encoding
  def self.unescape(string)
    unescaped = Rack::Utils.unescape(string)
    unescaped.valid_encoding? ? unescaped : string
  rescue ArgumentError
    string
  end
  private_class_method :unescape

  def self.slug(string)
    string.gsub(REGEXP, '').gsub(' ', '_').downcase
  end
end
