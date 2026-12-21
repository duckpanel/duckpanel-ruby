# frozen_string_literal: true

require 'minitest/autorun'
require 'duckpanel'
require 'socket'
require 'zlib'
require 'tmpdir'
require 'timeout'

# Local HTTP fixture for client tests.
module LocalServer
  def setup
    @dir = Dir.mktmpdir
    @server = TCPServer.new('127.0.0.1', 0)
    @endpoint = "http://127.0.0.1:#{@server.addr[1]}"
    @requests = Queue.new
    @responses = Queue.new
    @warnings = []
    @thread = Thread.new { loop { respond(@server.accept) } }
  end

  def respond(socket)
    headers = socket.gets("\r\n\r\n")
    body = socket.read(headers[/content-length: (\d+)/i, 1].to_i)
    @requests << [headers, body]
    status = @responses.empty? ? 204 : @responses.pop
    status = status.call if status.respond_to?(:call)
    socket.write("HTTP/1.1 #{status} Result\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
  rescue Errno::EPIPE, Errno::ECONNRESET
    nil
  ensure
    socket.close
  end

  def teardown
    @client&.close(timeout: 0.2)
    @thread.kill.join
    @server.close
    FileUtils.remove_entry(@dir)
  end

  def start(**options)
    @client = Duckpanel::Client.new('a+b', endpoint: @endpoint, storage_directory: @dir,
                                           logger: @warnings.method(:<<), **options)
  end

  def request
    Timeout.timeout(4) { @requests.pop }
  end

  def batch
    JSON.parse(Zlib.gunzip(request.last))
  end
end

class ClientTest < Minitest::Test
  include LocalServer

  def test_concurrent_delivery
    start(flush_at: 100)
    Array.new(8) do |i|
      Thread.new { 500.times { |j| @client.track('hit', { id: (500 * i) + j }) } }
    end.each(&:value)
    @client.flush
    assert_equal (0...4000).to_a, delivered_ids
    assert_empty @requests
  end

  def delivered_ids
    events = Array.new(40) { batch['events'] }.flatten
    events.map { |event| event.dig('props', 'id') }.sort
  end

  def test_timer_and_clamps
    start(flush_interval: 0, flush_at: 501, max_queued_events: 1)
    assert_equal 3, @warnings.grep(/^duckpanel: /).size
    @client.track(nil)
    @client.track('ok')
    assert_equal(['ok'], batch['events'].map { |e| e['event'] })
  end

  def first_body
    headers, body = request
    assert_match %r{POST /v1/batch\?key=a%2Bb }, headers
    body
  end

  def blocked_request
    gate = Queue.new
    @responses << lambda {
      gate.pop
      429
    } << 400
    start(flush_at: 1)
    @client.track('first')
    body = first_body
    Timeout.timeout(1) { @client.track('second') }
    [gate, body]
  end

  def test_serial_retry
    gate, body = blocked_request
    assert_empty @requests
    now = Time.now
    gate << true
    assert_equal 'second', batch['events'].first['event']
    assert_equal body, request.last
    assert_in_delta 1, Time.now - now, 0.35
  end

  def test_timeout
    @responses << lambda {
      sleep 0.25
      204
    }
    start(flush_at: 1, request_timeout: 0.1)
    @client.track('slow')
    assert_equal request.last, request.last
  end

  def test_restart
    @responses << 503
    start
    @client.track('offline')
    @client.close
    body = request.last
    start
    Timeout.timeout(0.7) { assert_equal body, @requests.pop.last }
  end

  def overflow
    gate = Queue.new
    @responses << lambda {
      gate.pop
      500
    }
    start(max_queued_events: 100, flush_at: 80)
    80.times { @client.track('item') }
    assert_equal 80, batch['events'].size
    21.times { @client.track('item') }
    gate << true
  end

  def test_eviction
    overflow
    @client.flush
    saved = batch
    assert_equal 80, saved.dig('sdk', 'dropped')
    assert_equal 21, saved['events'].length
    @client.track('next')
    @client.flush
    refute batch['sdk'].key?('dropped')
  end
end

class PersistenceTest < Minitest::Test
  include LocalServer

  def test_corruption
    start
    @client.track('saved')
    @client.close
    batch
    File.write(Dir["#{@dir}/*.json"].fetch(0), '{"')
    start
    assert_equal 1, @warnings.size
    @client.track('new')
    @client.flush
    assert_equal 1, batch['events'].size
  end

  def test_fork
    start
    pid = fork do
      @client.track('child')
      @client.flush(timeout: 2)
      exit! 0
    end
    Process.wait(pid)
    assert_equal 'child', batch['events'].first['event']
  end

  def test_fork_separates_live_queues
    start
    @client.track('parent')
    deliver_in_child
    @client.flush
    assert_equal %w[child parent], delivered_names
    assert_empty @requests
  end

  def deliver_in_child
    pid = fork do
      @client.track('child')
      @client.close
      exit! 0
    end
    Process.wait(pid)
  end

  def delivered_names
    Array.new(2) { batch['events'] }.flatten.map { |e| e['event'] }
  end

  def killed_family
    <<~CODE
      client = Duckpanel::Client.new('a+b', endpoint: ARGV.first, storage_directory: ARGV.last)
      client.track('parent')
      pid = fork do
        client.track('child')
        Process.kill('KILL', Process.pid)
      end
      Process.wait(pid)
      Process.kill('KILL', Process.pid)
    CODE
  end

  def test_adopt_all_dead_queues
    refute system(RbConfig.ruby, '-Ilib', '-rduckpanel', '-e', killed_family, @endpoint, @dir)
    start
    assert_equal %w[child parent], delivered_names.sort
  end

  def test_exit
    code = "Duckpanel.init('key', endpoint: ARGV.first, storage_directory: ARGV.last).track('exit')"
    assert system(RbConfig.ruby, '-Ilib', '-rduckpanel', '-e', code, @endpoint, @dir)
    assert_equal 'exit', batch['events'].first['event']
  end

  def test_hard_kill
    code = <<~CODE
      client = Duckpanel.init('a+b', endpoint: ARGV.first, storage_directory: ARGV.last)
      client.track('saved', {}, ttl: { days: 3 })
      Process.kill('KILL', Process.pid)
    CODE
    refute system(RbConfig.ruby, '-Ilib', '-rduckpanel', '-e', code, @endpoint, @dir)
    start
    @client.flush
    assert_equal 3, batch['events'].first['ttl_days']
  end
end

# Shared helpers for recovery from on-disk queues.
module JournalFixtures
  include LocalServer

  def snapshot
    Dir["#{@dir}/*.json"].fetch(0)
  end

  def seed(**state)
    start
    @client.close
    File.write(snapshot, JSON.generate(state))
  end

  def item(seq)
    Duckpanel::Wire.event("e#{seq}", seq, 'id', {})
  end

  def line(seq)
    "#{JSON.generate(seq: seq, event: item(seq))}\n"
  end

  def replay(lines, **options)
    File.write("#{snapshot}.journal", lines)
    start(**options)
    @client.flush
    batch
  end
end

class JournalTest < Minitest::Test
  include JournalFixtures

  def test_torn_tail
    seed
    result = replay("#{line(1)}{\"seq\":")
    assert_equal [item(1)], result['events']
    assert_empty @warnings
  end

  def failed_snapshot_after_replay
    storage = Duckpanel::Storage.new(@dir, 'a+b', @warnings.method(:<<))
    storage.save({})
    File.write("#{snapshot}.journal", "#{line(1)}{\"seq\":")
    state = {}
    storage.instance_variable_get(:@journal).replay(state)
    Dir.mkdir("#{snapshot}.tmp")
    storage.save(state)
    assert_includes @warnings, 'duckpanel: cannot save state'
    storage
  end

  def test_append_after_torn_tail_and_failed_snapshot
    storage = failed_snapshot_after_replay
    storage.append(item(2))
    storage.close
    start
    @client.flush
    assert_equal [item(1), item(2)], batch['events']
  end

  def test_post_snapshot_pre_truncate
    seed(events: [item(2)], journal_seq: 2)
    result = replay(line(1) + line(2) + line(3))
    assert_equal [item(2), item(3)], result['events']
  end

  def test_malformed_entries
    seed(events: [item(1)])
    result = replay("{\"seq\":2,\"event\":{}}\n[]\n#{line(3)}")
    assert_equal ['duckpanel: unreadable journal entry'], @warnings
    assert_equal [item(1), item(3)], result['events']
  end

  def test_unreadable_journal_preserves_snapshot
    seed(events: [item(1)])
    Dir.mkdir("#{snapshot}.journal")
    start
    assert_equal [item(1)], batch['events']
    assert_includes @warnings, 'duckpanel: cannot read journal'
  end

  def test_cap
    seed
    lines = (1..101).map { |seq| line(seq) }.join
    result = replay(lines, max_queued_events: 100, flush_at: 500)
    assert_equal (2..101).map { |seq| item(seq) }, result['events']
    assert_equal 1, result.dig('sdk', 'dropped')
  end

  def test_legacy_snapshot
    seed(events: [item(1)], id: 'legacy')
    start
    assert_equal [item(1)], batch['events']
    assert_equal 'legacy', JSON.parse(File.read(snapshot))['id']
  end
end

class AdoptedJournalTest < Minitest::Test
  include JournalFixtures

  def kill_after_track
    code = <<~CODE
      client = Duckpanel::Client.new('a+b', endpoint: ARGV.first, storage_directory: ARGV.last)
      client.track('saved')
      Process.kill(:KILL, Process.pid)
    CODE
    pid = Process.spawn(RbConfig.ruby, '-Ilib', '-rduckpanel', '-e', code, @endpoint, @dir)
    assert_equal Signal.list['KILL'], Process.wait2(pid).last.termsig
  end

  def pending_journal
    assert_empty JSON.parse(File.read(snapshot))['events']
    journal = "#{snapshot}.journal"
    assert_equal 'saved', JSON.parse(File.read(journal)).dig('event', 'event')
    journal
  end

  def test_adoption_cuts_torn_tail_before_snapshot
    kill_after_track
    path = pending_journal
    complete = File.read(path)
    File.write(path, '{"seq":', mode: 'a')
    storage = Duckpanel::Storage.new(@dir, 'a+b', @warnings.method(:<<))
    storage.load { |state| assert_equal 'saved', state.dig('events', 0, 'event') }
    assert_equal complete, File.read(path)
  ensure
    storage&.close
  end

  def test_killed_process_adopted_once
    kill_after_track
    journal = pending_journal
    start
    @client.close
    assert_equal(['saved'], batch['events'].map { |e| e['event'] })
    refute_path_exists journal
    start
    @client.flush
    assert_empty @requests
  end
end

class SnapshotTest < Minitest::Test
  include LocalServer

  module Counts
    attr_reader :writes, :appends

    def replace(body)
      super
      (@writes ||= []) << Thread.current
    end

    def append(event)
      super
      @appends = @appends.to_i + 1
    end
  end

  def setup
    super
    start(flush_at: 500)
    @storage = @client.instance_variable_get(:@storage).extend(Counts)
    @path = Dir["#{@dir}/*.json"].fetch(0)
  end

  def snapshot_state
    JSON.parse(File.read(@path))
  end

  def test_burst
    2000.times { @client.track('burst') }
    wait_for_burst
    assert_equal 2000, @storage.appends
    assert_equal 4, @storage.writes.count(Thread.current)
    assert_operator @storage.writes.size, :<=, 8
  end

  def wait_for_burst
    4.times { request }
    Timeout.timeout(1) { sleep 0.005 until snapshot_state['batches'].empty? }
  end

  def test_snapshot_deadline
    @client.track('one')
    Timeout.timeout(1) { sleep 0.005 until File.empty?("#{@path}.journal") }
    assert_equal(['one'], snapshot_state['events'].map { |item| item['event'] })
  end

  def test_immediate_saves
    actions = [[:identify, 'id'], [:register, { a: 1 }], [:reset], [:opt_out], [:opt_in], [:flush], [:close]]
    actions.each_with_index do |args, index|
      @client.public_send(*args)
      assert_equal index + 1, @storage.writes.count(Thread.current), args.first.to_s
    end
  end

  def test_delivery_saved_before_next_request
    ready = Queue.new
    @responses << -> { ready.pop } << lambda {
      @remaining = snapshot_state['batches'].size
      204
    }
    1000.times { @client.track('hit') }
    ready << 204
    2.times { request }
    @client.flush
    assert_equal 1, @remaining
  end
end
