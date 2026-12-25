# frozen_string_literal: true

require_relative 'identity_test'

# Fixed clocks for device timer assertions.
module DeviceTimerFixture
  include IdentityFixture

  def setup
    super
    @ms = 0
    start(clock: -> { Time.at(100) }, monotonic_clock: -> { @ms }, app_version: '1.2', ttl: { days: 7 })
  end

  def durations
    events.map { |item| item.dig('props', '$duration_ms') }
  end
end

class DeviceTimerTest < Minitest::Test
  include DeviceTimerFixture

  def test_checkout
    assert_nil @client.time('checkout')
    @ms += 1234
    assert_nil @client.time_end('checkout', cart: 3)
    items = events
    assert_equal(['$timing'], items.map { |item| item['event'] })
    assert_equal [100_000, 7], items.first.values_at('time', 'ttl_days')
    assert_equal ['checkout', 1234, 3], items.first['props'].values_at('$name', '$duration_ms', 'cart')
  end

  def test_restart
    @client.time_end('missing')
    @client.time('a')
    @ms += 100
    @client.time('a')
    @ms += 50
    2.times { @client.time_end('a') }
    assert_equal ['duckpanel: timer missing not running', 'duckpanel: timer a restarted',
                  'duckpanel: timer a not running'], @warnings
    assert_equal [50], durations
  end

  def test_limit
    101.times { |i| @client.time("t#{i}") }
    @client.time_end('t100')
    @client.time_end('t0')
    assert_equal ['duckpanel: too many timers', 'duckpanel: timer t100 not running'], @warnings
    assert_equal [0], durations
  end

  def test_range
    [86_400_001, 86_400_000, 1.4, 2.5].each do |duration|
      @ms = 0
      @client.time('a')
      @ms = duration
      @client.time_end('a')
    end
    assert_equal ['duckpanel: timer duration out of range'], @warnings
    assert_equal [86_400_000, 1, 3], durations
  end

  def test_names
    ['', 4, nil, 'x' * 256].each do |name|
      @client.time(name)
      @client.time_end(name)
      assert_equal ['duckpanel: timer name must contain 1 to 255 characters',
                    "duckpanel: timer #{name} not running"], @warnings.shift(2)
    end
  end

  def test_properties
    @client.register('plan' => 'pro', '$platform' => 'super')
    @client.time('a')
    @client.time_end('a', x: 1)
    props = events.first['props']
    automatic = @client.instance_variable_get(:@auto).slice('$platform', '$os', '$os_version', '$app_version')
    assert_equal (automatic.keys + %w[$name $duration_ms x $session_id $session_start]).sort, props.keys.sort
    refute_equal 'super', props['$platform']
  end

  def test_invalid_properties_consume_timer
    [{ '$x' => 1 }, { big: 'x' * 9000 }, 'bad'].each do |props|
      @client.time('a')
      @client.time_end('a', props)
      @client.time_end('a')
    end
    @client.time('a')
    @client.time_end('a', nil)
    assert_timer_warnings
    assert_equal [0], durations
  end

  def assert_timer_warnings
    reasons = ['reserved timer property', 'property value exceeds 8192 bytes; event dropped',
               'timer properties must be a Hash']
    assert_equal reasons.flat_map { |s| ["duckpanel: #{s}", 'duckpanel: timer a not running'] }, @warnings
  end

  def test_trail
    @client.track('$timing')
    @client.time('a')
    @client.time_end('a')
    @client.capture_error(RuntimeError.new('oops'))
    items = events
    assert_equal(%w[$timing $error], items.map { |item| item['event'] })
    assert_empty items.last.dig('props', '$trail')
    assert_equal ["duckpanel: $timing is the SDK's own event name; event dropped"], @warnings
  end
end

class DeviceTimerLifecycleTest < Minitest::Test
  include DeviceTimerFixture

  def test_consent
    @client.time('a')
    @client.opt_out
    @client.time('')
    @client.time_end('missing')
    assert_empty @warnings
    @client.opt_in
    @client.time_end('a')
    assert_equal ['duckpanel: timer a not running'], @warnings
    @client.flush
    assert_empty @requests
  end

  def test_reset
    @client.time('a')
    @client.reset
    @client.time_end('a')
    assert_equal [0], durations
  end

  def test_facade
    assert_output(nil, "duckpanel: time before init is ignored\n") { Duckpanel.time('a') }
  end

  def test_default_clock
    clock = Duckpanel::Timing.monotonic({})
    assert_operator clock.call, :<=, clock.call
  end
end
