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

    def screen(name)
      synchronize do
        value = screen_name(name)
        next unless value

        @screen = value
        add_crumb(t: (@clock.call.to_r * 1000).floor, kind: 'screen', message: value) unless @out
      end
      nil
    end

    private

    def valid_screen_name?(name)
      name.is_a?(String) && !name.empty? && name.valid_encoding? &&
        (name.encoding == Encoding::UTF_8 || name.ascii_only?)
    end

    def screen_name(name)
      unless valid_screen_name?(name)
        warning('duckpanel: screen name required')
        return
      end

      warning('duckpanel: screen name cut to 200 characters') if name.length > 200
      name[0, 200]
    end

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

      props['$session_start'] = true unless session == @marked
      append_event(event, props, properties, time, ttl)
      @marked = session
      @session = session
      @last_event = time
    end

    def append_event(event, props, properties, time, ttl)
      days = TTL.for_event(event, time, @ttl, ttl, logger: method(:warning))
      item = Wire.event(event, (time.to_r * 1000).floor, @id, props, ttl_days: days)
      append(item, properties)
    end

    def session_at(time)
      @last_event && time - @last_event > 1800 ? SecureRandom.uuid : @session
    end

    def automatic_props(session, groups = @groups)
      props = @auto.merge('$session_id' => session)
      props['$groups'] = groups.dup unless groups.empty?
      props
    end

    def merged(properties, session, groups = @groups)
      return properties unless properties.is_a?(Hash)

      caller_props = Validation.drop_reserved(properties.transform_keys(&:to_s), method(:warning))
      props = @super_props.merge(automatic_props(session, groups))
      props['$screen_name'] = @screen if @screen
      props.merge!(caller_props)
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
      add_crumb(crumb)
    end

    def add_crumb(crumb)
      @trail << crumb
      @trail.shift if @trail.size > 100
    end
  end
end
