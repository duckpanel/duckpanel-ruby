# frozen_string_literal: true

require 'English'
require_relative 'identity'
require_relative 'groups'
require_relative 'tracking'
require_relative 'device_timing'
require_relative 'error_capture'
require_relative 'delivery'
require_relative 'settings'
require_relative 'storage'
require_relative 'transport'
require_relative 'outbox'

module Duckpanel
  # Thread-safe analytics client with one serial delivery worker.
  class Client
    extend ClientConstruction
    include Delivery
    include Settings
    include Identity
    include DeviceGroups
    include Tracking
    include DeviceTiming
    include ErrorCapture

    def initialize(key, **options)
      @options = options
      @logger = options.fetch(:logger, Kernel.method(:warn))
      configure_clocks(options)
      configure_device
      @mutex = Mutex.new
      @changed = ConditionVariable.new
      @key = key
      @transport = Transport.new(options[:endpoint], key, options.fetch(:request_timeout, 30))
      start
      at_exit { uncaught($ERROR_INFO) } if options[:capture_errors].equal?(true)
    end

    def flush(timeout: nil)
      synchronize do
        next if @out

        deadline = now + timeout if timeout
        @outbox.build(@size)
        save
        wait_for_delivery(deadline)
      end
    end

    def close(timeout: 5)
      flush(timeout: timeout)
      @mutex.synchronize do
        @closed = true
        @storage.close
        @changed.broadcast
      end
    end

    private

    def configure_device
      @auto = Automatic.properties(@options[:app_version]).merge(Automatic.release(@options))
      configure
      @performance = performance(@options[:performance])
      @performance_sample_rate = sample_rate(@options.fetch(:performance_sample_rate, 1))
    end

    def configure_clocks(options)
      @clock = options.fetch(:clock, Time.method(:now))
      @timers = {}
      @monotonic = Timing.monotonic(options)
    end

    def start
      @pid = Process.pid
      @limiter = ErrorLimiter.new
      directory = @options.fetch(:storage_directory) { File.expand_path('~/.duckpanel') }
      @storage ? fresh_session : fresh_identity
      @storage&.close
      @storage = Storage.new(directory, @key, method(:warning))
      recover
      @tick = now + @interval
      @worker = Thread.new { deliver }
    end

    def recover
      @outbox = Outbox.new({}, @limit)
      @storage.load do |state|
        @outbox.adopt(state, @size)
        restore_identity(state)
      end
      @sample ||= rand
      @out = @choice.nil? ? @options.fetch(:opt_out_by_default, false) : @choice
      @outbox = Outbox.new({}, @limit) if @out
      save
    end

    def synchronize
      @mutex.synchronize do
        return if @closed

        start if @pid != Process.pid
        yield
      end
    rescue StandardError => e
      warning("duckpanel: invalid input (#{e.class})")
    end

    def save
      @snapshot_deadline = nil
      @storage.save(@outbox.snapshot.merge(identity_snapshot))
      @changed.broadcast
    end
  end
end
