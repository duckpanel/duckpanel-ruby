# frozen_string_literal: true

module Duckpanel
  # Owned by the client mutex. Only retry deadlines are process-local.
  class Outbox
    Batch = Struct.new(:body, :event_count, :attempts, :due) do
      def retry_later(now)
        self.due = now + ([300, 2**[attempts, 9].min].min * rand(0.8..1.2))
        self.attempts += 1
      end
    end

    def initialize(state, limit)
      @limit = limit
      @events = state.fetch('events', [])
      @dropped = state.fetch('dropped', 0)
      raise ArgumentError unless @events.is_a?(Array) && @events.all?(Hash) && unsigned?(@dropped)

      @batches = state.fetch('batches', []).map { |body, attempts| restore(body, attempts) }
      trim
    end

    def adopt(state, size)
      saved = Outbox.new(state, @limit)
      saved.build(size)
      @batches.concat(saved.batches)
      @dropped += saved.dropped
      trim
    end

    def snapshot
      { events: @events, dropped: @dropped, batches: @batches.map { |b| [b.body, b.attempts] } }
    end

    def append(event, size)
      @events << event
      trim
      build(size) if @events.size >= size
    end

    def count
      @events.size + @batches.sum(&:event_count)
    end

    def pending?
      !@events.empty?
    end

    def build(size)
      until @events.empty?
        events = @events.shift(size)
        body = Wire.batch(events, dropped: @dropped).freeze
        @batches << Batch.new(body, events.size, 0, 0)
        @dropped = 0
      end
    end

    def next_batch
      @batches.min_by(&:due)
    end

    def include?(batch)
      @batches.include?(batch)
    end

    def finish(batch, retrying, now)
      return unless include?(batch)

      retrying ? batch.retry_later(now) : @batches.delete(batch)
    end

    protected

    attr_reader :batches, :dropped

    private

    def unsigned?(value)
      value.is_a?(Integer) && !value.negative?
    end

    def restore(body, attempts)
      events = JSON.parse(body).fetch('events')
      raise ArgumentError unless events.is_a?(Array) && events.size.between?(1, 500) && unsigned?(attempts)

      Batch.new(body.freeze, events.size, attempts, 0)
    end

    def trim
      excess = count - @limit
      while excess.positive?
        count = @batches.empty? ? @events.shift(excess).size : @batches.shift.event_count
        @dropped += count
        excess -= count
      end
    end
  end
end
