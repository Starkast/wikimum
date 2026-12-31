# frozen_string_literal: true

require "puma/commonlogger"

# Leaves query strings out of Puma's request log, they can have login codes
module RequestLog
  private

  def log(env, ...)
    super(env.merge("QUERY_STRING" => ""), ...)
  end
end

Puma::CommonLogger.prepend(RequestLog)
