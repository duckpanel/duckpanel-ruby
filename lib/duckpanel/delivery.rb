# frozen_string_literal: true

module Duckpanel
  # The worker releases the client mutex during HTTP and timed waits.
  module Delivery
    private

    def now
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end

    def wait_for_delivery(deadline)
      while (batch = @outbox.next_batch) && batch.due <= now
        remaining = deadline - now if deadline
        break if remaining && remaining <= 0

        @changed.wait(@mutex, remaining)
      end
    end

    def deliver
      while (batch = @mutex.synchronize { await_batch })
        next unless @mutex.synchronize { !@closed && !@out && @outbox.include?(batch) }

        retrying = @transport.retry?(batch.body)
        @mutex.synchronize do
          return if @closed

          @outbox.finish(batch, retrying, now)
          save
        end
      end
    end

    def await_batch
      until @closed
        run_timers
        batch = @outbox.next_batch
        return batch if batch && batch.due <= now

        delay = [@tick, @snapshot_deadline, batch&.due].compact.min - now
        @changed.wait(@mutex, delay) if delay.positive?
      end
    end

    def run_timers
      tick if now >= @tick
      save if @snapshot_deadline && now >= @snapshot_deadline
    end

    def tick
      @tick = now + @interval
      return unless @outbox.pending?

      @outbox.build(@size)
      save
    end
  end
end
