# frozen_string_literal: true

require_relative 'timing'

module Duckpanel
  # Named timers belong to the client and share its lock.
  module DeviceTiming
    TIMING_AUTOMATIC = %w[$platform $os $os_version $app_version $release $update_id $environment].freeze

    def time(name)
      synchronize do
        next if @out
        next warning('duckpanel: timer name must contain 1 to 255 characters') unless Validation.valid_name?(name)

        start_timer(name)
      end
      nil
    end

    def time_end(name, props = {})
      synchronize do
        next if @out

        started = @timers.delete(name)
        next warning("duckpanel: timer #{name} not running") unless started

        ms = Timing.elapsed_ms(started, @monotonic.call)
        next warning('duckpanel: timer duration out of range') unless ms

        queue_timing(name, ms, props)
      end
      nil
    end

    private

    def start_timer(name)
      if @timers.key?(name)
        warning("duckpanel: timer #{name} restarted")
      elsif @timers.size >= 100
        return warning('duckpanel: too many timers')
      end
      @timers[name] = @monotonic.call
    end

    def queue_timing(name, duration, props)
      queued = enqueue('$timing', nil, nil) do |session|
        automatic = @auto.slice(*TIMING_AUTOMATIC)
        automatic['$session_id'] = session
        automatic['$session_start'] = true if session != @marked
        merged = Timing.properties(props, automatic, name, duration, method(:warning))
        merged if merged && Validation.valid?('$timing', merged, logger: method(:warning), sdk: true)
      end
      return unless queued

      @outbox.pending? ? schedule_snapshot : save
    end
  end
end
