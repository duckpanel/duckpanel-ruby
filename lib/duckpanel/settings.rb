# frozen_string_literal: true

module Duckpanel
  # Normalize client options once, before starting delivery.
  module Settings
    PERFORMANCE_DEFAULTS = %i[app_start screen_load web_vitals hangs frames network].to_h { |kind| [kind, true] }.freeze

    def warning(message)
      @logger.respond_to?(:call) ? @logger.call(message) : @logger.warn(message)
    rescue StandardError
      nil
    end

    private

    def configure
      @performance = performance(@options[:performance])
      @performance_sample_rate = sample_rate(@options.fetch(:performance_sample_rate, 1))
      @size = clamp(:flush_at, 50, 1, 500)
      @interval = clamp(:flush_interval, 10, 1, 600)
      @limit = clamp(:max_queued_events, 10_000, 100, 100_000)
      @ttl = TTL.validate(@options[:ttl], @clock.call, logger: method(:warning))
    end

    def performance(value)
      return PERFORMANCE_DEFAULTS if value.nil?
      return PERFORMANCE_DEFAULTS.merge(value.transform_keys(&:to_sym)) if valid_performance?(value)

      warning('duckpanel: invalid performance, using defaults')
      PERFORMANCE_DEFAULTS
    end

    def valid_performance?(value)
      value.is_a?(Hash) && value.all? do |key, enabled|
        (key.is_a?(String) || key.is_a?(Symbol)) && PERFORMANCE_DEFAULTS.key?(key.to_sym) &&
          [true, false].include?(enabled)
      end
    end

    def sample_rate(value)
      unless value.is_a?(Numeric) && value.real? && !value.to_f.nan?
        warning('duckpanel: invalid performance_sample_rate, using 1')
        return 1
      end

      warning('duckpanel: performance_sample_rate clamped to 0–1') unless value.between?(0, 1)
      value.clamp(0, 1)
    end

    def clamp(name, default, low, high)
      value = @options.fetch(name, default)
      result = value.is_a?(Numeric) && value.finite? ? value.to_i.clamp(low, high) : default
      warning("duckpanel: #{name} #{value} is out of range #{low}–#{high}; using #{result}") unless result == value
      result
    end
  end
end
