# frozen_string_literal: true

require "uri"

class Page < Sequel::Model
  one_to_many :revisions
  one_to_many :uploads
  one_to_many :bot_credentials
  many_to_one :author, class: :User

  SEARCH_IN_COLUMNS = %i(title content description).freeze

  CONCEALED = "concealed"
  PUBLIC = "public"
  CRAWLABLE = "crawlable"
  VISIBILITIES = [CONCEALED, PUBLIC, CRAWLABLE].freeze

  dataset_module do
    def with_concealed_if(allowed_to_see_concealed)
      return self if allowed_to_see_concealed

      self.exclude(visibility: CONCEALED)
    end

    # Look up by slug case-insensitively. The route normalizes the request
    # slug through Slug.slugify (which lowercases), but pages created before
    # Slug.slugify started downcasing preserved their title's casing in the
    # slug column — see GitHub issue #138. Comparing on `lower(slug)` keeps
    # those legacy rows reachable.
    def with_slug(slug)
      self.where(Sequel.function(:lower, :slug) => slug)
    end

    def search(query)
      terms = query.to_s.strip.split

      return self.where { false } if terms.empty?

      self.full_text_search(SEARCH_IN_COLUMNS, terms, rank: true, plain: true)
    end
  end

  def before_create
    self.slug = Slug.slugify(self.title)
  end

  def before_save
    self.compiled_content = Markup.to_html(self.content)
    self.updated_on = Time.now
    self.title_char = Title.new(self.title).first_char
    self.sha1 = self.calculate_sha1
  end

  def after_update
    super
    if concealed?
      bot_credentials_dataset.active.where(owner_starkast: false).update(revoked_on: Time.now)
    end
  end

  def revise!
    new_revision = Revision.new
    self.values.each do |key, value|
      # Revisions have no visibility column; Revision#visibility delegates to the page.
      next if %i(id visibility).include?(key)
      new_revision[key] = value
    end
    new_revision.page_id = self.id
    new_revision.save

    self.revision += 1
  end

  def concealed?
    visibility == CONCEALED
  end

  def crawlable?
    visibility == CRAWLABLE
  end

  def slug_for_uri
    URI.encode_uri_component(self.slug)
  end

  def calculate_sha1
    Digest::SHA1.hexdigest(self.to_hash.values.join)
  end
end
