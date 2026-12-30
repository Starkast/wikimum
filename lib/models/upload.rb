# frozen_string_literal: true

class Upload < Sequel::Model
  # Shown by the browser, anything else is downloaded. SVG can carry scripts,
  # but still works in <img>, which ignores Content-Disposition.
  INLINE_TYPES = %w[image/avif image/gif image/jpeg image/png image/webp].freeze
  MEDIA_TYPE = %r{\A[\w.+-]+/[\w.+-]+}

  plugin :lazy_attributes, :data

  many_to_one :page
  many_to_one :author, class: :User

  def before_create
    self.created_on = Time.now
  end

  def path
    "/#{page.slug}/uploads/#{id}/"
  end

  def markdown_reference
    if image?
      "![#{filename}](#{path})"
    else
      "[#{filename}](#{path})"
    end
  end

  # The stored content type is whatever the uploader claimed
  def media_type
    content_type.to_s.downcase[MEDIA_TYPE] || "application/octet-stream"
  end

  def inline?
    INLINE_TYPES.include?(media_type)
  end

  def image?
    content_type&.start_with?("image/")
  end
end
