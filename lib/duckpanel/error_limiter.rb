# frozen_string_literal: true

module Duckpanel
  # The client mutex protects the sliding windows. Hash insertion order tracks recency.
  class ErrorLimiter
    Window = Struct.new(:times, :suppressed)

    def initialize
      @keys = {}
    end

    def admit(key, time)
      window = @keys.delete(key) || Window.new([], 0)
      evict(time) if @keys.size >= 1000
      @keys[key] = window
      admit_window(window, time)
    end

    private

    def admit_window(window, time)
      window.times.shift while window.times.first && window.times.first <= time - 60
      if window.times.size >= 5
        window.suppressed += 1
        return
      end

      window.times << time
      window.suppressed.tap { window.suppressed = 0 }
    end

    def evict(time)
      @keys.delete_if { |_, window| window.times.last <= time - 60 }
      @keys.shift if @keys.size >= 1000
    end
  end
end
