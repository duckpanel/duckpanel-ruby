# frozen_string_literal: true

require 'date'

module Duckpanel
  # Calendar lifetimes are measured from the event's UTC date.
  module TTL
    WARNING = 'duckpanel: ttl must be { months, weeks, days } in whole numbers, adding up to 1 to 3650 days; ignored'
    MAX_DAYS = 3650

    module_function

    def days(ttl, time)
      parts = ttl.transform_keys(&:to_s)
      start = time.getutc.to_date
      finish = start >> parts.fetch('months', 0).to_i
      (finish - start).to_i + (7 * parts.fetch('weeks', 0).to_i) + parts.fetch('days', 0).to_i
    end

    def validate(ttl, time, logger: Kernel.method(:warn))
      return if ttl.nil?
      return ttl.dup.freeze if valid_parts?(ttl) && days(ttl, time).between?(1, MAX_DAYS)

      logger.call(WARNING)
      nil
    end

    def valid_parts?(ttl)
      return false unless ttl.is_a?(Hash)

      ttl.all? do |key, value|
        %w[months weeks days].include?(key.to_s) && whole_number?(value)
      end
    end

    def whole_number?(value)
      return false unless value.is_a?(Integer) || value.is_a?(Float)

      value.finite? && value.between?(0, MAX_DAYS) && value == value.to_i
    end

    def for_event(name, time, default, ttl = nil, logger: Kernel.method(:warn))
      limit = days(default, time).clamp(1, MAX_DAYS) if default
      return limit if name.start_with?('$')

      own = validate(ttl, time, logger: logger)
      own ? [limit, days(own, time)].compact.min : limit
    end
  end
end
