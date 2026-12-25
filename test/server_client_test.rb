# frozen_string_literal: true

require_relative 'client_test'
require 'open3'

module ServerFixture
  include LocalServer

  def server(**options)
    @sdk = Duckpanel::ServerClient.new('a+b', endpoint: @endpoint, storage_directory: @dir,
                                              logger: @warnings.method(:<<), **options)
  end

  def teardown
    @sdk&.shutdown
    super
  end
end

class ServerGroupsTest < Minitest::Test
  include ServerFixture

  def test_per_call_groups
    server
    @sdk.track('u', 'with', {}, groups: { company: 'acme' })
    @sdk.track('u', 'without')
    @sdk.track('u', 'invalid', {}, groups: { 'Company' => 'acme' })
    @sdk.context('u').increment('views', groups: { 'company' => 'other' })
    @sdk.flush
    groups = batch['events'].map { |event| event['props']['$groups'] }
    assert_equal [{ 'company' => 'acme' }, nil, nil, { 'company' => 'other' }], groups
    assert_equal 1, @warnings.size
  end

  def test_missing_group_arguments
    server
    @sdk.group
    @sdk.group('u')
    @sdk.group('u', 'company')
    @sdk.flush
    assert_equal 3, @warnings.size
    assert_empty @requests
  end

  def test_empty_and_non_object_groups
    server
    @sdk.track('u', 'empty', groups: {})
    assert_empty @warnings
    @sdk.track('u', 'invalid', groups: [])
    @sdk.flush
    assert_equal 1, @warnings.size
    events = batch['events']
    assert_equal(%w[empty invalid], events.map { |event| event['event'] })
    events.each { |event| refute event['props'].key?('$groups') }
  end

  def test_context_error_does_not_inherit_groups
    server
    context = @sdk.context('u')
    context.track('with', groups: { company: 'acme' })
    context.capture_error(RuntimeError.new('oops'))
    @sdk.flush
    tracked, error = batch['events']
    assert_equal({ 'company' => 'acme' }, tracked['props']['$groups'])
    assert_equal '$error', error['event']
    refute error['props'].key?('$groups')
  end

  def test_group_set
    server(release: '1')
    assert_nil @sdk.group('user-2', 'company', 'acme', { plan: 'pro' })
    @sdk.flush
    event = batch['events'].first
    assert_equal ['$group_set', 'user-2'], event.values_at('event', 'distinct_id')
    assert_equal ['company', 'acme', { 'plan' => 'pro' }, '1'],
                 event['props'].values_at('$group_type', '$group_id', '$set', '$release')
    refute event['props'].key?('$groups')
    assert_empty @warnings
  end

  def test_invalid_group_properties
    server
    @sdk.group('u', 'company', 'acme', [])
    @sdk.flush
    assert_equal 1, @warnings.size
    assert_empty @requests
  end

  def test_ignored_groups
    server
    @sdk.group('u', 'company', 'acme')
    assert_empty @warnings
    @sdk.group('u', 'Company', 'acme')
    @sdk.group('u', 'company', nil, {})
    @sdk.group('', 'company', 'acme', {})
    @sdk.track('u', '$group_set')
    @sdk.flush
    assert_equal 4, @warnings.size
    assert_empty @requests
  end
end

class ServerClientTest < Minitest::Test
  include ServerFixture

  def test_reserved_error_properties
    server(default_props: { '$session_start' => true })
    @sdk.context('u', { '$groups' => 1 }).capture_error(RuntimeError.new('oops'))
    @sdk.flush
    assert_empty batch['events'].first['props'].slice('$session_start', '$groups')
    assert_equal 1, @warnings.size
  end

  def test_reserved_properties
    server(default_props: { '$session_start' => true })
    context = @sdk.context('u', { '$referrer_host' => 'x' })
    context.track('a', { '$groups' => 1 })
    @sdk.flush
    props = batch['events'].first['props']
    assert_empty props.slice('$session_start', '$referrer_host', '$groups')
    assert_equal 1, @warnings.size
  end

  def test_invalid_ids
    server
    %i[identify reset register opt_out opt_in].each { |name| refute_respond_to @sdk, name }
    [nil, '', 42].each { |id| invalid_calls(id) }
    @sdk.track
    @sdk.flush
    assert_equal 19, @warnings.size
    assert_empty @requests
  end

  def invalid_calls(id)
    @sdk.track(id, 'x')
    @sdk.set_user_properties(id, {})
    @sdk.set_once(id, {})
    @sdk.increment(id, 'x')
    @sdk.context(id)
    @sdk.capture_error('bad', distinct_id: id)
  end

  def test_missing_id
    server
    @sdk.increment('views')
    @sdk.set_once
    @sdk.set_user_properties
    @sdk.context
    @sdk.flush
    assert_equal 4, @warnings.size
    assert_empty @requests
  end

  def test_context
    server(default_props: { '$platform' => 'bad', x: 0, y: 0 })
    Array.new(20) do |i|
      Thread.new { @sdk.context(i.to_s, x: i, y: i).track('event', { y: 42 }, time: 123) }
    end.each(&:value)
    @sdk.flush
    events = batch['events']
    assert_equal 20, events.size
    events.each { |e| check_event(e) }
    assert_empty Dir.children(@dir)
  end

  def check_event(event)
    assert_equal 123, event['time']
    assert_equal({ 'x' => event['distinct_id'].to_i, 'y' => 42, '$platform' => 'server',
                   '$runtime' => 'ruby', '$runtime_version' => RUBY_VERSION }, event['props'])
  end

  def test_reserved_events
    server
    names = %w[$timing $app_start $screen_load $web_vitals $hang $frame_stats $network_stats]
    names.each { |name| @sdk.track('u', name) }
    assert_equal names.map { |name| "duckpanel: #{name} is the SDK's own event name; event dropped" }, @warnings
    @sdk.flush
    assert_empty @requests

    @sdk.track('u', 'valid')
    @sdk.set_user_properties('u', { x: 1 })
    @sdk.flush
    assert_equal(%w[valid $set], batch['events'].map { |event| event['event'] })
  end

  def test_validation
    server
    @sdk.track('a', '$error')
    @sdk.track('a', 'large', (1..253).to_h { |i| [i, i] })
    @sdk.flush
    assert_equal 2, @warnings.size
    assert_empty @requests
  end

  def test_wire
    server(ttl: { weeks: 1 })
    @sdk.track('a', 'x', ttl: { days: 2 })
    handle = @sdk.context('b')
    handle.set_user_properties({ x: 2 })
    handle.set_once({ y: 3 }, distinct_id: 'c')
    handle.increment('z')
    @sdk.flush
    check_wire(batch['events'])
  end

  def check_wire(events)
    assert_equal(%w[a b c b], events.map { |e| e['distinct_id'] })
    assert_equal([2, 7, 7, 7], events.map { |e| e['ttl_days'] })
    assert_equal([{ 'x' => 2 }, { 'y' => 3 }, { 'z' => 1 }],
                 events.drop(1).map { |e| e['props'][e['event']] })
  end
end

class ServerContextTest < Minitest::Test
  include ServerFixture

  def test_context_without_valid_id
    server
    [nil, '', 4].each do |id|
      handle = context_without_id(id)
      handle.track('e', {}, distinct_id: 'u')
      handle.time('job', distinct_id: 'u').end
      handle.capture_error(RuntimeError.new('oops'))
      @sdk.flush
      check_context_events(batch['events'])
      assert_empty @warnings
    end
  end

  def context_without_id(id)
    warning = 'duckpanel: distinct_id must be a nonempty string'
    handle = @sdk.context(id, ctx: 1)
    assert_equal [warning], @warnings
    assert_instance_of Duckpanel::ServerContext, handle
    handle.track('e')
    assert_equal [warning, warning], @warnings
    @warnings.clear
    handle
  end

  def check_context_events(events)
    assert_equal(%w[e $timing $error], events.map { |event| event['event'] })
    assert_equal(%w[u u $server], events.map { |event| event['distinct_id'] })
    assert_equal 1, events.dig(0, 'props', 'ctx')
    refute events[1]['props'].key?('ctx')
  end
end

class ServerErrorTest < Minitest::Test
  include ServerFixture

  def test_errors
    server(before_send: ->(r) { r unless r['$error_message'] == 'discard' })
    @sdk.capture_error('discard')
    @sdk.capture_error('oops', context: { n: 1 })
    handle = @sdk.context('bound')
    6.times { handle.capture_error('other') }
    @sdk.flush
    check_errors(batch['events'])
  end

  def test_absolute_frame_file
    server
    @sdk.capture_error(assert_raises(RuntimeError) { raise 'oops' })
    @sdk.flush
    assert_equal File.expand_path(__FILE__), batch.dig('events', 0, 'props', '$frames', 0, 'file')
  end

  def test_frames
    server(before_send: ->(report) { report if report.fetch('$mechanism') })
    line = __LINE__ + 1
    error = assert_raises(RuntimeError) { raise 'oops' }
    @sdk.capture_error(error)
    @sdk.flush
    frames = batch.dig('events', 0, 'props', '$frames')
    assert_equal line, frames.first['line']
    frames.each { |frame| refute frame.key?('column') }
  end

  def check_errors(events)
    events.each { |event| assert_equal 'exception', event.dig('props', '$mechanism') }
    assert_equal(['$server'] + (['bound'] * 5), events.map { |e| e['distinct_id'] })
    assert_equal [[], 'production', { 'n' => 1 }],
                 events.first['props'].values_at('$trail', '$environment', '$context')
  end
end

class ServerDeliveryTest < Minitest::Test
  include ServerFixture

  def test_eviction
    server(max_queued_events: 100, flush_at: 500)
    102.times { |i| @sdk.track(i.to_s, 'x') }
    @sdk.flush
    data = batch
    assert_equal 2, data.dig('sdk', 'dropped')
    assert_equal '2', data.dig('events', 0, 'distinct_id')
    @sdk.track('x', 'y')
    @sdk.flush
    refute batch.dig('sdk', 'dropped')
  end

  def test_interval_and_upper_bound
    server(flush_interval: 1, shutdown_timeout_ms: 60_001).track('a', 'timed')
    assert_match(/using 60000/, @warnings.first)
    assert_equal 'timed', batch.dig('events', 0, 'event')
  end

  def test_retry
    @responses << 500
    server(flush_at: 1).track('a', 'x')
    headers, body = request
    assert_includes headers, '/v1/batch?key=a%2Bb'
    assert_equal body, request.last
  end

  def test_blocked_flush
    gate = Queue.new
    @responses << -> { gate.pop }
    server(shutdown_timeout_ms: 30).track('a', 'x')
    waiter = Thread.new { @sdk.flush }
    request
    Timeout.timeout(1) { @sdk.shutdown }
    assert waiter.join(0.2)
    assert_match(/1 undelivered/, @warnings.first)
  ensure
    gate << 204
  end

  def test_shutdown
    server(shutdown_timeout_ms: -1).track('a', 'x')
    @sdk.shutdown
    @sdk.track('a', 'x')
    @sdk.flush
    assert_match(/using 0/, @warnings.first)
    assert_match(/1 undelivered/, @warnings[1])
    assert_equal 4, @warnings.size
  end
end

class ServerProcessTest < Minitest::Test
  include ServerFixture

  def test_release_trap
    out, = child("c.shutdown; puts Signal.trap('TERM', 'DEFAULT')")
    assert_equal "DEFAULT\n", out
    assert_equal 1, batch['events'].size
  end

  def child(code, before: '', options: '')
    script = <<~CODE
      #{before}
      c = Duckpanel::ServerClient.new('key', endpoint: #{@endpoint.inspect}#{options})
      c.track('a', 'queued')
      #{code}
    CODE
    Open3.capture3(RbConfig.ruby, '-Ilib', '-rduckpanel', '-e', script)
  end

  def test_exit_and_signals
    assert_predicate child('').last, :success?
    assert_equal 'queued', batch['events'].first['event']
  end

  def test_term
    signal = "Process.kill('TERM', Process.pid); sleep 2"
    assert_equal Signal.list['TERM'], child(signal).last.termsig
    assert_equal 'queued', batch['events'].first['event']
  end

  def test_existing_trap
    signal = "Process.kill('TERM', Process.pid); sleep 2"
    assert_equal 23, child(signal, before: "trap('TERM') { exit 23 }").last.exitstatus
    assert_equal 1, batch['events'].size
  end

  def test_crash
    assert_equal 1, child("raise 'oops'").last.exitstatus
    assert_equal 1, batch['events'].size
  end

  REQUESTED_EXITS = {
    'raise Interrupt' => [nil, Signal.list['INT']],
    "Process.kill('INT', Process.pid); sleep 2" => [nil, Signal.list['INT']],
    'exit 3' => [3, nil],
    'abort' => [1, nil],
    "raise SignalException, 'HUP'" => [nil, Signal.list['HUP']]
  }.freeze

  def test_requested_exits
    REQUESTED_EXITS.each do |code, expected|
      out, _, result = child(code, before: "at_exit { puts 'ran' }", options: ', capture_errors: true')
      assert_equal "ran\n", out, code
      assert_equal expected, [result.exitstatus, result.termsig], code
      assert_equal ['queued'], batch['events'].map { |event| event['event'] }, code
    end
  end

  def test_opt_in
    out, _, result = child("raise 'oops'", before: "at_exit { puts 'ran' }", options: ', capture_errors: true')
    assert_equal "ran\n", out
    assert_equal 1, result.exitstatus
    error = batch['events'].last
    assert_equal ['$error', '$server'], error.values_at('event', 'distinct_id')
    assert_equal 'exception', error.dig('props', '$mechanism')
    assert_equal [true, false], error['props'].values_at('$fatal', '$handled')
  end
end

class ServerCaptureTest < Minitest::Test
  include ServerFixture

  def test_capture_error_id_order
    handle = server.context('bound')
    handle.capture_error('first', distinct_id: 'explicit')
    handle.capture_error('second')
    @sdk.capture_error('third')
    ['', 42].each { |id| handle.capture_error('invalid', distinct_id: id) }
    @sdk.flush
    assert_equal 2, @warnings.size
    assert_equal %w[explicit bound $server], received_ids
    assert_empty @requests
  end

  def adapter_replies(commands = error_commands)
    out, err, status = Open3.capture3(RbConfig.ruby, '-Ilib', 'conformance/server_adapter.rb',
                                      stdin_data: commands)
    assert status.success?, err
    out.lines.map { |line| JSON.parse(line) }
  end

  def test_adapter_timing
    replies = adapter_replies(timing_commands)
    refute(replies.any? { |reply| reply['ok'] == false })
    assert_equal '0', replies[2]['value']
    event = batch['events'].first
    assert_equal '$timing', event['event']
    assert_equal 42, event.dig('props', '$duration_ms')
  end

  def timing_commands
    <<~JSON
      {"cmd":"init","key":"key","options":{"endpoint":"#{@endpoint}"}}
      {"cmd":"time","distinct_id":"u","name":"import"}
      {"cmd":"clock","advance_ms":42}
      {"cmd":"time_end","timer":"0"}
      {"cmd":"flush"}
      {"cmd":"close"}
    JSON
  end

  def test_adapter_capture_error_id_order
    replies = adapter_replies
    refute(replies.any? { |reply| reply['ok'] == false })
    assert_equal(2, replies.count { |reply| reply['warning'] })
    assert_equal %w[explicit bound $server], received_ids
    assert_empty @requests
  end

  def error_commands
    <<~JSON
      {"cmd":"init","key":"key","options":{"endpoint":"#{@endpoint}"}}
      {"cmd":"context","distinct_id":"bound"}
      {"cmd":"capture_error","context":"0","message":"first","distinct_id":"explicit"}
      {"cmd":"capture_error","context":"0","message":"second"}
      {"cmd":"capture_error","message":"third"}
      {"cmd":"capture_error","context":"0","message":"invalid","distinct_id":""}
      {"cmd":"capture_error","context":"0","message":"invalid","distinct_id":42}
      {"cmd":"close"}
    JSON
  end

  def received_ids
    batch['events'].map { |event| event['distinct_id'] }
  end

  def test_fork
    server.track('parent', 'x')
    pid = fork do
      @sdk.track('child', 'y')
      @sdk.shutdown
      exit! 0
    end
    assert_predicate Process.wait2(pid).last, :success?
    assert_equal ['child'], received_ids
    @sdk.flush
    assert_equal 'parent', batch.dig('events', 0, 'distinct_id')
  end
end

class ServerFacadeTest < Minitest::Test
  include ServerFixture

  def setup
    super
    @facade = Class.new(Duckpanel::ServerClient)
  end

  def test_before_init
    %i[track group set_user_properties set_once increment capture_error flush shutdown context].each do |name|
      assert_output('', /before init/) { assert_nil @facade.public_send(name) }
    end
  end

  def test_first_settings_stand
    @sdk = @facade.init('first', endpoint: @endpoint, logger: @warnings.method(:<<))
    assert_same @sdk, @facade.init('second')
    assert_match(/already/, @warnings.fetch(0))
    @facade.track('user', 'ready')
    @facade.flush
    assert_includes request.first, 'key=first'
  end
end
