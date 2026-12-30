# frozen_string_literal: true

require_relative '../test_helper'
require_relative '../../lib/services/slug'

class SlugTest < Minitest::Test
  def test_slug
    title = 'ape'
    assert_equal 'ape', Slug.slugify(title)
  end

  def test_slug_with_sentence
    title = 'this is a sentence'
    assert_equal 'this_is_a_sentence', Slug.slugify(title)
  end

  def test_slug_should_downcase
    title = 'Ape'
    assert_equal 'ape', Slug.slugify(title)
  end

  def test_slug_with_umlaut
    title = 'Historik för Starkast'
    assert_equal 'historik_för_starkast', Slug.slugify(title)
  end

  def test_slug_with_escaped_space
    title = 'Historik%20för%20Starkast'
    assert_equal 'historik_för_starkast', Slug.slugify(title)
  end

  def test_slug_with_literal_percent
    assert_equal '100_bomull', Slug.slugify('100% bomull')
    assert_equal '100', Slug.slugify('100%')
    assert_equal 'ff', Slug.slugify('%ff')
  end
end
