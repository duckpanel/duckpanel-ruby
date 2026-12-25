# frozen_string_literal: true

module Duckpanel
  # Check track input after all property sources have been merged.
  module Validation
    RESERVED = %w[$timing $app_start $screen_load $web_vitals $hang $frame_stats $network_stats $group_set].freeze

    RESERVED_PROPERTIES = %w[$session_start $groups $referrer_host $utm_source $utm_medium
                             $utm_campaign $utm_term $utm_content].freeze

    module_function

    def drop_reserved(props, logger)
      names = props.keys & RESERVED_PROPERTIES
      return props if names.empty?

      logger.call("duckpanel: #{names.join(', ')} reserved; property dropped")
      props.except(*names)
    end

    def valid?(name, merged_props, logger: Kernel.method(:warn), sdk: false)
      reason = problem(name, merged_props, sdk: sdk)
      return true unless reason

      logger.call("duckpanel: #{reason}; event dropped")
      false
    end

    def problem(name, props, sdk: false)
      return 'event name must contain 1 to 255 characters' unless valid_name?(name)
      return "$error is the SDK's own report name" if name == '$error'
      return "#{name} is the SDK's own event name" if !sdk && RESERVED.include?(name)
      return 'properties must be an object' unless props.is_a?(Hash)

      check_properties(props)
    end

    def check_properties(props)
      check_values(JSON.parse(JSON.generate(props)))
    rescue StandardError
      'properties cannot be encoded as JSON'
    end

    def valid_name?(name)
      name.is_a?(String) && name.encode('UTF-8').valid_encoding? && name.length.between?(1, 255)
    rescue EncodingError
      false
    end

    def check_values(props)
      return 'more than 255 properties' if props.size > 255

      props.each_value do |value|
        return 'property value exceeds 8192 bytes' if JSON.generate(value).bytesize > 8192
        return 'property value exceeds depth 3' if too_deep?(value)
      end
      nil
    end

    def too_deep?(value, remaining = 3)
      value = value.values if value.is_a?(Hash)
      value.is_a?(Array) && (remaining.zero? || value.any? { |child| too_deep?(child, remaining - 1) })
    end
  end
end
