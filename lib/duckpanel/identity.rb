# frozen_string_literal: true

module Duckpanel
  # Identity, consent and session changes share the delivery mutex.
  module Identity
    def distinct_id
      synchronize { @id.dup }
    end

    def identify(id)
      synchronize do
        next if @out || id == @id

        unless id.is_a?(String) && !id.empty? && id.valid_encoding?
          next warning('duckpanel: identify() needs a user id, ignored')
        end

        @id = id.encode('UTF-8').dup
        enqueue('$identify', { '$anon_distinct_id' => @anon }, nil)
        save
      end
    end

    def register(properties)
      synchronize do
        next if @out

        props = Validation.drop_reserved(properties.transform_keys(&:to_s), method(:warning))
        @super_props.merge!(JSON.parse(JSON.generate(props)))
        save
      end
    end

    # Contract API names describe operations, not attribute writers.
    # rubocop:disable Naming/AccessorMethodName
    def set_user_properties(properties)
      track('$set', { '$set' => properties })
    end

    def set_once(properties)
      track('$set_once', { '$set_once' => properties })
    end

    # rubocop:enable Naming/AccessorMethodName

    def increment(name, by = 1)
      track('$add', { '$add' => { name => by } })
    end

    def reset
      synchronize do
        fresh_identity
        save
      end
    end

    def opt_out
      consent(true)
    end

    def opt_in
      consent(false)
    end

    def opted_out?
      synchronize { @out }
    end

    private

    def consent(out)
      synchronize do
        @choice = @out = out
        @timers.clear if out
        @chosen_at = Process.clock_gettime(Process::CLOCK_REALTIME, :nanosecond)
        @trail = []
        @outbox = Outbox.new({}, @limit) if out
        save
      end
    end

    def fresh_identity
      @anon = @id = SecureRandom.uuid
      @super_props = {}
      @groups = {}
      fresh_session
    end

    def fresh_session
      @trail = []
      @session = SecureRandom.uuid
      @last_event = nil
    end

    def restore_identity(state)
      restore_choice(state)
      sample = state['sample']
      @sample ||= sample if sample.is_a?(Float) && (0...1).cover?(sample)
      return unless state['id'].is_a?(String)

      @id = state['id']
      @anon = state.fetch('anon', @id)
      @super_props = Validation.drop_reserved(state.fetch('super', {}), method(:warning))
      @groups = Groups.map_problem(state['groups']) ? {} : state['groups']
    end

    def restore_choice(state)
      timestamp = state.fetch('chosen_at', 0)
      return unless timestamp > @chosen_at.to_i

      @chosen_at = timestamp
      @choice = state['choice']
    end

    def identity_snapshot
      { sample: @sample, id: @id, anon: @anon, super: @super_props, groups: @groups,
        choice: @choice, chosen_at: @chosen_at.to_i }
    end
  end
end
