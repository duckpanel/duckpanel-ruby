# frozen_string_literal: true

require_relative 'timing'

module Duckpanel
  # A single-use timing handle. Refused timers have no callback.
  class Timer
    def initialize(logger = nil, &finish)
      @logger = logger
      @finish = finish
      @mutex = Mutex.new
    end

    def end(props = {})
      finish = @mutex.synchronize { @finish.tap { @finish = nil } }
      return @logger&.call('duckpanel: timer already ended') unless finish

      finish.call(props)
    end
  end

  # Timings bypass default and context properties.
  module ServerTiming
    def time(distinct_id = nil, name = nil)
      timer = nil
      synchronize do
        next unless valid_id?(distinct_id) && valid_timer_name?(name)

        started = @monotonic.call
        timer = Timer.new(method(:warning)) do |props|
          synchronize { finish_timer(distinct_id, name, started, props) }
        end
      end
      timer || Timer.new
    end

    private

    def configure_clocks(options)
      @clock = options.fetch(:clock, Time.method(:now))
      @monotonic = Timing.monotonic(options)
    end

    def valid_timer_name?(name)
      return true if Validation.valid_name?(name)

      warning('duckpanel: timer name must contain 1 to 255 characters')
      false
    end

    def finish_timer(id, name, started, props)
      ms = Timing.elapsed_ms(started, @monotonic.call)
      return warning('duckpanel: timer duration out of range') unless ms

      merged = Timing.properties(props, ServerClient::AUTOMATIC, name, ms, method(:warning))
      return unless merged && Validation.valid?('$timing', merged, logger: method(:warning), sdk: true)

      enqueue(id, '$timing', merged, @clock.call, nil)
    end
  end
end
