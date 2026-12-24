# frozen_string_literal: true

module Duckpanel
  # Profile updates use the same validation and delivery path as ordinary events.
  module ServerUpdates
    def set_user_properties(id = nil, props = {}, **options)
      track(id, '$set', { '$set' => props }, **options)
    end

    def set_once(id = nil, props = {}, **options)
      track(id, '$set_once', { '$set_once' => props }, **options)
    end

    def increment(id = nil, name = nil, by = 1, **options)
      return warning('duckpanel: increment requires distinct_id and name') if name.nil?

      track(id, '$add', { '$add' => { name => by } }, **options)
    end
  end

  # A request owns its handle. The client never retains it.
  class ServerContext
    def initialize(client, id, props)
      @client = client
      @id = id.dup.freeze
      @props = JSON.parse(JSON.generate(props))
    end

    %i[track set_user_properties set_once increment].each do |name|
      define_method(name) do |*args, distinct_id: @id, **options|
        @client.public_send(name, distinct_id, *args, **options, scope: @props)
      end
    end

    def time(name, distinct_id: @id)
      @client.time(distinct_id, name)
    end

    def capture_error(error, distinct_id: @id || '$server', context: {})
      @client.capture_error(error, distinct_id: distinct_id, context: context, scope: @props)
    end
  end
end
