# frozen_string_literal: true

require "rack"

# What Rack raises for requests it can't parse and Sinatra doesn't answer with
# 400 itself. Sinatra can't match them by Rack::BadRequest, which is a module.
module BadRequest
  ERRORS = [
    Rack::QueryParser::QueryLimitError,
    Rack::Multipart::BoundaryTooLongError,
    Rack::Multipart::MissingInputError,
    Rack::Multipart::MultipartPartLimitError,
    Rack::Multipart::MultipartTotalPartLimitError,
  ].freeze
end
