# frozen_string_literal: true

require_relative 'identity_test'
require_relative 'server_client_test'

class PerformanceTest < Minitest::Test
  include IdentityFixture

  DEFAULTS = %i[app_start screen_load web_vitals hangs frames network].to_h { |kind| [kind, true] }.freeze

  def check_options(expected: DEFAULTS, rate: 1, warnings: [], **options)
    @warnings.clear
    start(**options)
    assert_equal warnings, @warnings
    assert_equal expected, @client.instance_variable_get(:@performance)
    assert_equal rate, @client.instance_variable_get(:@performance_sample_rate)
    @client.close
  end

  def test_defaults
    check_options
    check_options(performance: nil)
  end

  def test_frames
    [:frames, 'frames'].each do |key|
      check_options(performance: { key => false }, expected: DEFAULTS.merge(frames: false))
    end
  end

  def test_invalid_performance
    ['x', { frames: 'no' }, { frames: false, bogus: true }, { bogus: true }].each do |value|
      check_options(performance: value, warnings: ['duckpanel: invalid performance, using defaults'])
    end
  end

  def test_rate
    check_options(performance_sample_rate: 0.25, rate: 0.25)
    warnings = ['duckpanel: performance_sample_rate clamped to 0–1']
    check_options(performance_sample_rate: 1.5, warnings: warnings)
    check_options(performance_sample_rate: -1, rate: 0, warnings: warnings)
  end

  def test_invalid_rate
    ['x', true, Float::NAN].each do |value|
      check_options(performance_sample_rate: value, warnings: ['duckpanel: invalid performance_sample_rate, using 1'])
    end
  end
end

class StoredSampleTest < Minitest::Test
  include IdentityFixture

  def sample
    value = @client.instance_variable_get(:@sample)
    assert_instance_of Float, value
    assert_includes 0...1, value
    assert_equal value, JSON.parse(File.read(Dir["#{@dir}/*.json"].fetch(0))).fetch('sample')
    value
  end

  def test_persistence
    start
    original = sample
    @client.close
    start
    %i[reset opt_out opt_in].each do |action|
      assert_equal original, sample
      @client.public_send(action)
    end
    assert_equal original, sample
  end

  def store(name, state)
    File.write("#{@dir}/#{Digest::SHA256.hexdigest('a+b')}#{name}.json", JSON.generate(state))
  end

  def test_first_valid_sample
    [1.0, 0, -0.1, 0.0, 0.5].each_with_index { |value, index| store(".#{index}", sample: value) }
    start
    assert_equal 0.0, sample
  end

  def test_queue_recovery
    [{}, { sample: 'x' }, { sample: 2 }].each do |state|
      store('', state.merge(events: [{ event: 'saved' }]))
      start
      sample
      assert_equal(['saved'], events.map { |item| item['event'] })
      @client.close
      File.delete(Dir["#{@dir}/*.json"].fetch(0))
    end
  end
end

class ServerPerformanceTest < Minitest::Test
  include ServerFixture

  def test_server_ignores_performance_options
    server(performance_sample_rate: 'x', performance: 'x')
    assert_empty @warnings
  end
end
