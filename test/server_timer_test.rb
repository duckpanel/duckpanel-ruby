# frozen_string_literal: true

require_relative 'server_client_test'

class ServerTimerTest < Minitest::Test
  include ServerFixture

  def timed_server
    @now = 0
    @wall = Time.at(100)
    server(monotonic_clock: -> { @now }, clock: -> { @wall }, default_props: { ignored: true })
  end

  def events
    @sdk.flush
    batch['events']
  end

  def test_timing
    timed_server
    timer = @sdk.time('u-9', 'job')
    @now += 40
    @wall = Time.at(90)
    timer.end(ok: true)
    sent = events
    assert_equal 1, sent.size
    assert_equal ['$timing', 'u-9', 90_000], sent.first.values_at('event', 'distinct_id', 'time')
    assert_equal({ '$platform' => 'server', '$runtime' => 'ruby', '$runtime_version' => RUBY_VERSION,
                   'ok' => true, '$name' => 'job', '$duration_ms' => 40 }, sent.first['props'])
  end

  def test_context
    timed_server
    context = @sdk.context('bound', ctx: 1)
    context.time('job').end
    context.time('job', distinct_id: 'other').end
    sent = events
    assert_equal(%w[bound other], sent.map { |event| event['distinct_id'] })
    sent.each { |event| refute event['props'].key?('ctx') }
  end

  def test_end_once
    timed_server
    [{}, 'bad'].each do |props|
      timer = @sdk.time('u', 'job')
      timer.end(props)
      timer.end
      assert_equal 'duckpanel: timer already ended', @warnings.last
    end
    assert_equal 1, events.size
  end

  def test_refused
    timed_server
    ['', 4, nil].each { |id| assert_inert(id, 'job') }
    assert_inert('u', 'x' * 256)
    assert_equal 'duckpanel: timer name must contain 1 to 255 characters', @warnings.last
    @sdk.shutdown
    assert_inert('u', 'job')
    assert_empty @requests
  end

  def assert_inert(id, name)
    count = @warnings.size
    timer = @sdk.time(id, name)
    assert_instance_of Duckpanel::Timer, timer
    assert_equal count + 1, @warnings.size
    timer.end
    assert_equal count + 1, @warnings.size
  end

  def test_before_init
    assert_output('', "duckpanel: time before init is ignored\n") do
      timer = Duckpanel::ServerClient.time('u', 'job')
      assert_instance_of Duckpanel::Timer, timer
      timer.end
    end
  end

  def test_duration
    timed_server
    [86_400_001, 86_400_000, 1.4, 2.5].each do |duration|
      @now = 0
      timer = @sdk.time('u', 'job')
      @now = duration
      timer.end
    end
    assert_equal 1, @warnings.size
    assert_equal([86_400_000, 1, 3], events.map { |event| event['props']['$duration_ms'] })
  end

  def test_props
    timed_server
    [{ '$x' => 1 }, { big: 'x' * 9000 }, 'bad', nil].each { |props| @sdk.time('u', 'job').end(props) }
    assert_equal 3, @warnings.size
    assert_equal 1, events.size
  end

  def test_concurrent_end
    timed_server
    timer = @sdk.time('u', 'job')
    Array.new(2) { Thread.new { timer.end } }.each(&:value)
    assert_equal 1, events.size
    assert_equal ['duckpanel: timer already ended'], @warnings
  end

  def test_default_clock
    server
    clock = @sdk.instance_variable_get(:@monotonic)
    first = clock.call
    assert_operator clock.call, :>=, first
  end
end
