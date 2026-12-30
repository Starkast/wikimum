# frozen_string_literal: true

# PostgreSQL rejects text with null bytes or invalid UTF-8
module StorableText
  module_function

  def all?(value)
    case value
    when String then value.valid_encoding? && !value.include?("\0")
    when Array  then value.all? { |item| all?(item) }
    when Hash   then value.all? { |key, item| all?(key) && all?(item) }
    else true
    end
  end
end
