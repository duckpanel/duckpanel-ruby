# frozen_string_literal: true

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
      @monotonic = options.fetch(:monotonic_clock) { -> { Process.clock_gettime(Process::CLOCK_MONOTONIC, :float_millisecond) } }
    end

    def valid_timer_name?(name)
      return true if Validation.valid_name?(name)

      warning('duckpanel: timer name must contain 1 to 255 characters')
      false
    end

    def finish_timer(id, name, started, props)
      ms = (@monotonic.call - started).round
      return warning('duckpanel: timer duration out of range') unless ms.between?(0, 86_400_000)

      merged = timer_properties(props.nil? ? {} : props, name, ms)
      return unless merged && Validation.valid?('$timing', merged, logger: method(:warning), sdk: true)

      enqueue(id, '$timing', merged, @clock.call, nil)
    end

    def timer_properties(props, name, duration)
      unless props.is_a?(Hash)
        warning('duckpanel: timer properties must be a Hash')
        return
      end

      props = props.transform_keys(&:to_s)
      if props.keys.any? { |key| key.start_with?('$') }
        warning('duckpanel: reserved timer property')
        return
      end

      ServerClient::AUTOMATIC.merge(props, '$name' => name, '$duration_ms' => duration)
    end
  end
end
