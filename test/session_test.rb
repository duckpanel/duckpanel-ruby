# frozen_string_literal: true

require_relative 'client_test'

class SessionTest < Minitest::Test
  include LocalServer

  def marks
    @client.flush
    batch['events'].map { |event| event['props'].fetch('$session_start', :absent) }
  end

  def test_session_boundaries
    time = Time.now
    start(clock: -> { time })
    @client.track('a')
    @client.track('b')
    time += 1801
    @client.track('c')
    @client.reset
    @client.track('d')
    assert_equal [true, :absent, true, true], marks
  end

  def test_restart
    start
    @client.track('a')
    @client.close
    batch
    start
    @client.track('b')
    assert_equal [true], marks
  end

  def test_refused_events
    start
    @client.opt_out
    @client.track('ignored')
    @client.opt_in
    @client.track('')
    @client.track('invalid', [])
    @client.track('a')
    assert_equal [true], marks
  end

  def test_rate_limited_error_leaves_mark_for_next_event
    start(clock: -> { Time.at(1000) })
    capture = -> { @client.capture_error(RuntimeError.new('oops')) }
    5.times { capture.call }
    @client.reset
    capture.call
    @client.track('next')
    assert_equal [true, :absent, :absent, :absent, :absent, true], marks
  end

  def test_fork
    start
    @client.track('parent')
    assert_equal [true], marks
    pid = fork do
      @client.track('child')
      @client.flush(timeout: 2)
      exit! 0
    end
    Process.wait(pid)
    assert_equal [true], marks
  end

  def test_error_and_timing
    start
    @client.capture_error(RuntimeError.new('oops'))
    @client.track('a')
    @client.reset
    @client.time('job')
    @client.time_end('job', { '$groups' => 1 })
    @client.track('b')
    assert_equal [true, :absent, true, :absent], marks
  end

  def test_reserved_properties
    start
    @client.register('$session_start' => 'x', '$groups' => 1)
    @client.track('a', { '$session_start' => false, '$utm_source' => 'x' })
    @client.track('b', { '$session_start' => true })
    @client.flush
    first, second = batch['events'].map { |event| event['props'] }
    assert_equal 3, @warnings.size
    keys = %w[$session_start $utm_source $groups]
    assert_equal({ '$session_start' => true }, first.slice(*keys))
    assert_empty second.slice(*keys)
  end
end

class SessionPropertyLimitTest < Minitest::Test
  include LocalServer

  def limit_props(timing: false)
    auto = @client.instance_variable_get(:@auto)
    count = timing ? auto.slice(*Duckpanel::DeviceTiming::TIMING_AUTOMATIC).size + 3 : auto.size + 1
    Array.new(255 - count) { |i| ["key#{i}", i] }.to_h
  end

  def assert_first_event_dropped
    @client.track('next')
    @client.flush
    events = batch['events']
    event, *rest = events
    assert_match(/more than 255 properties; event dropped/, @warnings.first)
    assert_operator event['props'].size, :<=, 255
    assert_empty rest
    assert_equal 'next', event['event']
    assert_equal true, event['props']['$session_start']
  end

  def test_first_event_at_property_limit
    start
    @client.track('full', limit_props)
    assert_first_event_dropped
  end

  def test_first_timer_at_property_limit
    start
    @client.time('job')
    @client.time_end('job', limit_props(timing: true))
    assert_first_event_dropped
  end

  def test_second_event_at_property_limit
    start
    @client.track('first')
    @client.track('full', limit_props)
    @client.flush
    props = batch['events'].fetch(1)['props']
    assert_equal 255, props.size
    refute props.key?('$session_start')
  end
end
