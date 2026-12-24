# frozen_string_literal: true

require 'open3'
require_relative 'identity_test'

class UncaughtTest < Minitest::Test
  include IdentityFixture

  def test_uncaught
    seen = []
    start(before_send: lambda { |report|
      seen << report.values_at('$handled', '$fatal')
      report
    })
    @client.screen('Home')
    @client.send(:uncaught, RuntimeError.new('x'))
    @client.capture_error(RuntimeError.new('manual'))
    check_errors(seen)
  end

  def check_errors(seen)
    errors = events.select { |event| event['event'] == '$error' }
    assert_equal [[false, true], [true, false]], seen
    assert_equal(seen, errors.map { |event| event['props'].values_at('$handled', '$fatal') })
    assert_equal %w[exception Home], errors.first['props'].values_at('$mechanism', '$screen_name')
  end

  def test_ignored_exits
    start
    [Interrupt.new, SystemExit.new(3), SignalException.new('HUP'), nil].each do |error|
      @client.send(:uncaught, error)
    end
    @client.flush
    assert_empty @requests
  end

  def test_raising_callback
    start(before_send: ->(_) { raise 'bad' })
    @client.send(:uncaught, RuntimeError.new('x'))
    @client.flush
    assert_empty @requests
  end

  def test_opted_out
    start
    @client.opt_out
    @client.send(:uncaught, RuntimeError.new('x'))
    @client.opt_in
    @client.flush
    assert_empty @requests
  end

  def test_closed
    start(before_send: ->(_) { flunk })
    @client.close
    @client.send(:uncaught, RuntimeError.new('x'))
    assert_empty @requests
  end

  def test_saves_without_waiting_for_delivery
    gate = Queue.new
    @responses << -> { gate.pop }
    start(flush_at: 2)
    2.times { @client.track('first') }
    request
    Timeout.timeout(1) { @client.send(:uncaught, RuntimeError.new('x')) }
    state = saved_state
    assert_equal '$error', state.dig('events', 0, 'event')
  ensure
    gate << 204
  end

  def saved_state
    JSON.parse(File.read(Dir["#{@dir}/**/*.json"].first))
  end
end

class UncaughtExitTest < Minitest::Test
  include LocalServer

  def child(code, options = ', capture_errors: true')
    script = <<~CODE
      at_exit { puts 'ran' }
      Duckpanel.init('key', endpoint: #{@endpoint.inspect}, storage_directory: #{@dir.inspect}#{options})
      Duckpanel.track('queued')
      #{code}
    CODE
    Open3.capture3(RbConfig.ruby, '-Ilib', '-rduckpanel', '-e', script)
  end

  def crash(options)
    out, err, result = child("raise 'oops'", options)
    assert_equal "ran\n", out
    assert_includes err, 'oops (RuntimeError)'
    assert_equal [1, nil], [result.exitstatus, result.termsig]
    batch['events']
  end

  def test_opt_in
    received = crash(', capture_errors: true')
    assert_equal(%w[queued $error], received.map { |event| event['event'] })
    assert_equal [false, true], received.last['props'].values_at('$handled', '$fatal')
  end

  def test_requires_true
    ['', ", capture_errors: 'yes'"].each do |options|
      assert_equal(['queued'], crash(options).map { |event| event['event'] })
    end
    assert_empty @requests
  end

  REQUESTED_EXITS = {
    'raise Interrupt' => [nil, Signal.list['INT']],
    "Process.kill('INT', Process.pid)" => [nil, Signal.list['INT']],
    'exit 3' => [3, nil],
    'abort' => [1, nil],
    "raise SignalException, 'HUP'" => [nil, Signal.list['HUP']]
  }.freeze

  def test_requested_exits
    REQUESTED_EXITS.each do |code, expected|
      out, _, result = child(code)
      assert_equal "ran\n", out, code
      assert_equal expected, [result.exitstatus, result.termsig], code
      assert_equal ['queued'], batch['events'].map { |event| event['event'] }, code
    end
    assert_empty @requests
  end
end
