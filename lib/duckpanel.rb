# frozen_string_literal: true

require_relative 'duckpanel/version'

# Duckpanel analytics SDK.
module Duckpanel
  SDK_NAME = 'ruby'

  INIT_LOCK = Mutex.new

  def self.init(project_key, **options)
    INIT_LOCK.synchronize do
      @client&.warning('duckpanel: init was already called; the first settings stand')
      @client ||= Client.new(project_key, **options)
    end
  rescue StandardError
    warn('duckpanel: invalid settings')
    nil
  end

  %i[track identify register set_user_properties set_once increment reset flush opt_out opt_in
     opted_out? capture_error time time_end screen group].each do |name|
    define_singleton_method(name) do |*args, **options|
      return @client.public_send(name, *args, **options) if @client

      warn("duckpanel: #{name} before init is ignored")
    end
  end

  at_exit { @client&.close }
end

require_relative 'duckpanel/naming'
require_relative 'duckpanel/wire'
require_relative 'duckpanel/validation'
require_relative 'duckpanel/ttl'
require_relative 'duckpanel/endpoint'
require_relative 'duckpanel/client'
require_relative 'duckpanel/server_client'
