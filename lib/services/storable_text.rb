# frozen_string_literal: true

# PostgreSQL rejects text with null bytes or invalid UTF-8
module StorableText
  module_function

  def all?(value)
    case value
    when String then text?(value)
    when Array  then value.all? { |item| all?(item) }
    when Hash   then value.all? { |key, item| all?(key) && all?(item) }
    else true
    end
  end

  # Rack leaves the filename and type of an upload as binary, always valid
  def text?(string)
    utf8 = string.dup.force_encoding(Encoding::UTF_8)
    utf8.valid_encoding? && !utf8.include?("\0")
  end
end
