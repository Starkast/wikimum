# frozen_string_literal: true

require "httpx"
require "uri"
require "resolv"
require "ipaddr"

HTTPX::Plugins.load_plugin(:ssrf_filter)

# Rejects URLs early. The name can resolve to something else by the time it is
# fetched, so the fetch has to use the ssrf_filter plugin too.
class UrlValidator
  BLOCKED_HOSTS = %w[localhost].freeze

  def self.safe?(url)
    new(url).safe?
  end

  def initialize(url)
    @url = url
  end

  def safe?
    uri = URI.parse(@url)
    return false unless %w[http https].include?(uri.scheme)
    return false unless uri.host
    return false if BLOCKED_HOSTS.include?(uri.host.downcase)
    return false if private_ip?(uri.host)

    # Resolve DNS and check resolved IPs
    ips = resolve_ips(uri.host)
    return false if ips.empty?
    return false if ips.any? { |ip| private_ip?(ip) }

    true
  rescue URI::InvalidURIError, ArgumentError
    false
  end

  private

  def private_ip?(host)
    return false unless host

    HTTPX::Plugins::SsrfFilter.unsafe_ip_address?(IPAddr.new(host))
  rescue IPAddr::InvalidAddressError
    false
  end

  def resolve_ips(host)
    Resolv.getaddresses(host)
  rescue Resolv::ResolvError
    []
  end
end
