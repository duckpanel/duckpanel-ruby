# frozen_string_literal: true

require 'uri'

# Duckpanel analytics SDK.
module Duckpanel
  DEFAULT_ENDPOINT = 'https://ingest.duckpanel.io'
  INVALID_ENDPOINT = 'duckpanel: invalid endpoint; expected an http(s) base URL without query or fragment'

  def self.resolve_endpoint(value = nil, logger: Kernel.method(:warn))
    return DEFAULT_ENDPOINT if value.nil? || (value.is_a?(String) && value.match?(/\A[[:space:]]*\z/))
    return value.sub(%r{/+\z}, '') if valid_endpoint?(value)

    logger.respond_to?(:call) ? logger.call(INVALID_ENDPOINT) : logger.warn(INVALID_ENDPOINT)
    nil
  end

  def self.valid_endpoint?(value)
    return false unless value.is_a?(String)

    uri = URI.parse(value)
    uri.is_a?(URI::HTTP) && !uri.host.to_s.empty? && !uri.query && !uri.fragment
  rescue URI::Error
    false
  end
  private_class_method :valid_endpoint?

  # Reject invalid settings before starting storage or delivery workers.
  module ClientConstruction
    def new(key, endpoint: nil, **options)
      base = Duckpanel.resolve_endpoint(endpoint, logger: options.fetch(:logger, Kernel.method(:warn)))
      super(key, endpoint: base, **options) if base
    end
  end
end
