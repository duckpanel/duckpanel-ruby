# frozen_string_literal: true

require_relative 'automatic'

module Duckpanel
  # Merge and validate before committing an event or advancing the session.
  module Tracking
    def track(event, properties = {}, ttl: nil)
      synchronize do
        next if @out || !enqueue(event, properties, ttl)

        @outbox.pending? ? schedule_snapshot : save
      end
    end

    private

    def schedule_snapshot
      return if @snapshot_deadline

      @snapshot_deadline = now + 0.1
      @changed.broadcast
    end

    def enqueue(event, properties, ttl)
      time = @clock.call
      session = session_at(time)
      props = block_given? ? yield(session, time) : merged(properties, session)
      return unless block_given? ? props : Validation.valid?(event, props, logger: method(:warning))

      days = TTL.for_event(event, time, @ttl, ttl, logger: method(:warning))
      item = Wire.event(event, (time.to_r * 1000).floor, @id, props, ttl_days: days)
      append(item, properties)
      @session = session
      @last_event = time
    end

    def session_at(time)
      @last_event && time - @last_event > 1800 ? SecureRandom.uuid : @session
    end

    def merged(properties, session)
      return properties unless properties.is_a?(Hash)

      @super_props.merge(@auto, { '$session_id' => session }, properties.transform_keys(&:to_s))
    end

    def append(item, properties)
      copy = JSON.parse(JSON.generate(item))
      record_crumb(copy, properties) if properties
      @storage.append(copy)
      @outbox.append(copy, @size)
    end

    def record_crumb(copy, properties)
      crumb = { t: copy['time'], kind: 'event', message: copy['event'], data: JSON.parse(JSON.generate(properties)) }
      crumb.delete(:data) if JSON.generate(crumb).bytesize > 2048
      @trail << crumb
      @trail.shift if @trail.size > 100
    end
  end
end
