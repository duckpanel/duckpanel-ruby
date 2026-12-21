# frozen_string_literal: true

require 'socket'
require 'tmpdir'
require_relative '../lib/duckpanel'

# Count successful replacements separately for the caller and delivery worker.
module CountWrites
  COUNTS = Hash.new(0)

  private

  def replace(body)
    super.tap { COUNTS[Thread.current] += 1 }
  end
end

Duckpanel::Storage.prepend(CountWrites)

Dir.mktmpdir do |dir|
  # Reserve a loopback port without listening for connections.
  Socket.new(:INET, :STREAM).tap do |socket|
    socket.bind(Socket.sockaddr_in(0, '127.0.0.1'))
    endpoint = "http://127.0.0.1:#{socket.local_address.ip_port}"
    client = Duckpanel::Client.new('benchmark', endpoint: endpoint, storage_directory: dir, flush_at: 500)
    CountWrites::COUNTS.clear
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    5000.times { client.track('burst') }
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
    counts = CountWrites::COUNTS.dup
    puts "5000 tracks: #{(elapsed * 1000).round(3)} ms, #{counts.values.sum} full writes " \
         "(#{counts[Thread.current]} on caller)"
  ensure
    client&.close(timeout: 0)
    socket.close
  end
end
