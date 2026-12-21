# frozen_string_literal: true

module Duckpanel
  # Normalize client options once, before starting delivery.
  module Settings
    def warning(message)
      @logger.respond_to?(:call) ? @logger.call(message) : @logger.warn(message)
    rescue StandardError
      nil
    end

    private

    def configure
      @size = clamp(:flush_at, 50, 1, 500)
      @interval = clamp(:flush_interval, 10, 1, 600)
      @limit = clamp(:max_queued_events, 10_000, 100, 100_000)
      @ttl = TTL.validate(@options[:ttl], @clock.call, logger: method(:warning))
    end

    def clamp(name, default, low, high)
      value = @options.fetch(name, default)
      result = value.is_a?(Numeric) && value.finite? ? value.to_i.clamp(low, high) : default
      warning("duckpanel: #{name} #{value} is out of range #{low}–#{high}; using #{result}") unless result == value
      result
    end
  end
end
