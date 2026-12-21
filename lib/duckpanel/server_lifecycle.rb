# frozen_string_literal: true

require 'English'

module Duckpanel
  # One process hook drains all live clients. Never take a mutex inside a trap.
  module ServerLifecycle
    def flush(timeout: nil)
      synchronize do
        @outbox.build(@size)
        save
        wait_for_delivery(timeout && (now + timeout))
      end
    end

    def shutdown
      synchronize do
        @closing = true
        deadline = now + @timeout
        @outbox.build(@size)
        save
        @changed.wait(@mutex, deadline - now) while @outbox.next_batch && now < deadline
        stop_worker
      end
      ServerLifecycle.remove(self)
    end

    @clients = []
    @lock = Mutex.new

    def self.add(client)
      @lock.synchronize do
        install if @clients.empty?
        at_exit { finish($ERROR_INFO) } unless @registered
        @registered = true
        @clients << client
      end
    end

    def self.remove(client)
      @lock.synchronize do
        @clients.delete(client)
        return unless @clients.empty? && @previous

        current = Signal.trap('TERM', @previous)
        Signal.trap('TERM', current) unless current.equal?(@handler)
        @previous = nil
      end
    end

    def self.finish(error = nil)
      @lock.synchronize { @clients.dup }.each { |client| client.send(:finish, error) }
    end

    def self.install
      @handler = proc { terminate }
      previous = Signal.trap('TERM', @handler)
      if %w[DEFAULT SYSTEM_DEFAULT].include?(previous)
        @previous = previous
      else
        Signal.trap('TERM', previous)
      end
    end

    def self.terminate
      Thread.new do
        finish
      ensure
        Signal.trap('TERM', 'DEFAULT')
        Process.kill('TERM', Process.pid)
      end
    end

    private

    def stop_worker
      @closed = true
      remaining = @outbox.count
      @outbox = Outbox.new({}, @limit)
      save
      warning("duckpanel: #{remaining} undelivered events") if remaining.positive?
    end

    def finish(error)
      capture_error(error, fatal: true) if @options[:capture_errors] && error.is_a?(StandardError)
      shutdown
    end
  end
end
