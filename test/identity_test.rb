# frozen_string_literal: true

require_relative 'client_test'

# Shared local client assertions.
module IdentityFixture
  include LocalServer

  def events
    @client.flush
    batch.fetch('events')
  end

  def trail
    @client.instance_variable_get(:@trail).map { |c| c[:message] }
  end
end

class IdentityTest < Minitest::Test
  include IdentityFixture

  def test_reserved_names
    start
    names = %w[$timing $app_start $screen_load $web_vitals $hang $frame_stats $network_stats]
    names.each { |name| @client.track(name) }
    @client.track('$error')
    @client.track('valid')
    expected = names.map { |name| "duckpanel: #{name} is the SDK's own event name; event dropped" }
    assert_equal expected + ["duckpanel: $error is the SDK's own report name; event dropped"], @warnings
    assert_equal(['valid'], events.map { |item| item['event'] })
  end

  def test_identity
    start
    anon = @client.distinct_id
    assert_match(/-4...-[89ab]...-/, anon)
    @client.identify('')
    2.times { @client.identify('one') }
    assert_equal ['duckpanel: identify() needs a user id, ignored'], @warnings
    assert_equal ['$identify'], trail
    assert_equal 'one', events.first['distinct_id']
    restart_identity(anon)
  end

  def restart_identity(anon)
    @client.close
    start
    assert_equal 'one', @client.distinct_id
    @client.identify('two')
    assert_equal anon, events.first.dig('props', '$anon_distinct_id')
  end

  def test_updates
    start(ttl: { days: 9 })
    @client.set_user_properties(x: 1)
    @client.set_once(x: 2)
    @client.increment('x')
    @client.increment('x', 4)
    items = events
    assert_equal %w[$set $set_once $add $add], trail
    assert_equal([1, 2, 1, 4], items.map { |e| e.dig('props', e['event'], 'x') })
    assert_equal [9], items.map { |e| e['ttl_days'] }.uniq
  end

  def test_merge
    start(app_version: '2')
    @client.register('$platform' => 'wrong', '$session_id' => 'wrong', 'x' => 1)
    @client.track('first')
    @client.track('next', { x: 2, '$session_id' => 'mine' })
    first, second = events.map { |e| e['props'] }
    os = Duckpanel::Automatic.platform
    assert_equal [os, os, '2'], first.values_at('$platform', '$os', '$app_version')
    refute_equal 'wrong', first['$session_id']
    assert_equal [2, 'mine'], second.values_at('x', '$session_id')
  end

  def test_limit
    start
    @client.register(x: 1)
    @client.track('large', (1..254).to_h { |i| [i.to_s, i] })
    assert_match(/255 properties/, @warnings.first)
    assert_empty trail
  end

  def test_sessions
    time = Time.utc(2026, 1, 31)
    start(clock: -> { time }, ttl: { months: 1 })
    [0, 1800, 1801, 29 * 86_400].each do |delta|
      time += delta
      @client.track('hit')
    end
    check_sessions(events)
  end

  def check_sessions(items)
    a, b, c = items.map { |e| e.dig('props', '$session_id') }
    assert_equal a, b
    refute_equal b, c
    assert_equal([28, 28, 28, 31], items.map { |e| e['ttl_days'] })
  end

  def test_restart_and_reset
    start
    @client.register(x: 1)
    @client.track('before')
    first = events.first
    @client.close
    start
    @client.track('after')
    @client.reset
    assert_empty trail
    check_reset(first)
  end

  def check_reset(first)
    @client.track('reset')
    second, third = events
    assert_equal first['distinct_id'], second['distinct_id']
    refute_equal second['distinct_id'], third['distinct_id']
    assert_equal 1, second.dig('props', 'x')
    refute third['props'].key?('x')
    check_launches(first, second, third)
  end

  def check_launches(first, second, third)
    refute first['props'].key?('$app_version')
    assert_equal 3, [first, second, third].map { |e| e.dig('props', '$session_id') }.uniq.size
  end
end

class ConsentTest < Minitest::Test
  include IdentityFixture

  def test_project_snapshot_name
    start
    @client.opt_out
    prefix = '300273daf0bb57c239f83585d71ced54ce6b3b5fb81615abbeeb3f9cf5fae92f'
    assert_equal 1, Dir.glob("#{prefix}.*.json", base: @dir).size
    restart
    assert @client.opted_out?
  end

  def test_choices
    start
    @client.track('discard')
    @client.opt_out
    assert_empty trail
    restart
    assert @client.opted_out?
    check_silence
    check_in
    check_restart
  end

  def check_restart
    @client.close
    start(opt_out_by_default: true)
    refute @client.opted_out?
  end

  def restart
    @client.close
    start
  end

  def check_silence
    @client.track(nil)
    @client.identify('')
    @client.register(x: 1)
    @client.increment('x')
    assert_empty @warnings
    assert_empty trail
  end

  def check_in
    id = @client.distinct_id
    @client.opt_in
    @client.track('keep')
    @client.opt_in
    assert_empty trail
    assert_equal([[id, nil]], events.map { |e| [e['distinct_id'], e.dig('props', 'x')] })
  end

  def test_default_wipes_saved_retry
    save_retry
    start(opt_out_by_default: true)
    assert @client.opted_out?
    id = @client.distinct_id
    @client.reset
    refute_equal id, @client.distinct_id
    @client.opt_in
    @client.flush
    assert_empty @requests
  end

  def save_retry
    @responses << 500
    start
    @client.track('old')
    @client.close
    request
  end
end

class TransitionTest < Minitest::Test
  include IdentityFixture

  def blocked_request
    gate = Queue.new
    @responses << lambda {
      gate.pop
      500
    }
    start(flush_at: 1)
    @client.track('first')
    request
    gate
  end

  def test_in_flight
    gate = blocked_request
    @client.track('second')
    @client.opt_out
    @client.opt_in
    gate << true
    @client.track('third')
    assert_equal(['third'], events.map { |item| item['event'] })
  end

  def test_before_init
    _, stderr = capture_io { Duckpanel.track('ignore') }
    assert_includes stderr, 'duckpanel: track before init is ignored'
  end
end

class InitializationTest < Minitest::Test
  include IdentityFixture

  def test_second_init
    sdk = Duckpanel.dup
    @client = sdk.init('first', storage_directory: @dir, endpoint: @endpoint, logger: @warnings.method(:<<))
    assert_same @client, sdk.init('other', opt_out_by_default: true)
    refute @client.opted_out?
    assert_equal ['duckpanel: init was already called; the first settings stand'], @warnings
  end

  def test_restart_preserves_lifetimes
    @responses << 500
    start(ttl: { days: 9 })
    @client.track('short', ttl: { days: 2 })
    @client.track('$internal', ttl: { days: 2 })
    @client.close
    original = batch
    start(ttl: { days: 1 })
    assert_equal original, batch
    assert_equal([2, 9], original['events'].map { |e| e['ttl_days'] })
  end
end

# Pause after selection, releasing the client mutex for the consent change.
module SelectionGate
  def await_batch
    @returned << true if @selected
    batch = super
    return batch unless batch && !@selected

    @selected = true
    @ready << true
    @changed.wait(@mutex) until @released
    batch
  end

  def install_gate
    @ready = Queue.new
    @returned = Queue.new
    @mutex.synchronize { @changed.broadcast }
  end

  def change_consent
    Timeout.timeout(4) { @ready.pop }
    yield
    @mutex.synchronize do
      @released = true
      @changed.broadcast
    end
    Timeout.timeout(4) { @returned.pop }
  end
end

class SelectionTest < Minitest::Test
  include IdentityFixture

  def setup
    super
    @client = Class.new(Duckpanel::Client) { include SelectionGate }.new(
      'a+b', endpoint: @endpoint, storage_directory: @dir, flush_at: 1
    )
    @client.install_gate
    @client.track('discard')
  end

  def test_selected_batch_after_opt_out
    @client.change_consent { @client.opt_out }
    assert_empty @requests
  end

  def test_selected_batch_after_rapid_opt_in
    @client.change_consent do
      @client.opt_out
      @client.opt_in
    end
    assert_empty @requests
    @client.track('new')
    assert_equal 'new', events.first['event']
  end
end
