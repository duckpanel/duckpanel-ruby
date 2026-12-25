# frozen_string_literal: true

module Duckpanel
  # Shared clock and event rules for device and server timers.
  module Timing
    module_function

    def monotonic(options)
      options.fetch(:monotonic_clock) { -> { Process.clock_gettime(Process::CLOCK_MONOTONIC, :float_millisecond) } }
    end

    def elapsed_ms(started, ended)
      ms = (ended - started).round
      ms if ms.between?(0, 86_400_000)
    end

    def properties(props, automatic, name, duration, warn)
      unless props.nil? || props.is_a?(Hash)
        warn.call('duckpanel: timer properties must be a Hash')
        return
      end

      props = Validation.drop_reserved((props || {}).transform_keys(&:to_s), warn)
      if props.keys.any? { |key| key.start_with?('$') }
        warn.call('duckpanel: reserved timer property')
        return
      end

      automatic.merge(props, '$name' => name, '$duration_ms' => duration)
    end
  end
end
