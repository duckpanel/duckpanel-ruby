# frozen_string_literal: true

module Duckpanel
  # Optional process-wide client for applications with one project.
  module ServerFacade
    INIT_LOCK = Mutex.new

    def init(key, **options)
      INIT_LOCK.synchronize do
        @client&.warning('duckpanel: already initialized; the first settings stand')
        @client ||= new(key, **options)
      end
    end

    %i[track group set_user_properties set_once increment capture_error flush shutdown context time].each do |name|
      define_method(name) do |*args, **options|
        return @client.public_send(name, *args, **options) if @client

        warn("duckpanel: #{name} before init is ignored")
        Timer.new if name == :time
      end
    end
  end
end
