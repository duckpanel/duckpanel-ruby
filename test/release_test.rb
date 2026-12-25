# frozen_string_literal: true

require_relative 'server_client_test'

class ReleaseTest < Minitest::Test
  include ServerFixture

  OPTIONS = { release: 'r1', update_id: 'u1', environment: 'staging' }.freeze
  FIELDS = %w[$release $update_id $environment].freeze

  def test_device
    start(**OPTIONS)
    @client.track('a')
    @client.identify('u')
    @client.time('job')
    @client.time_end('job')
    @client.capture_error(RuntimeError.new('oops'))
    @client.flush
    assert_fields %w[a $identify $timing $error]
  end

  def test_server_init_beats_defaults_on_track_timing_and_error
    server(**OPTIONS, default_props: { '$release' => 'default' })
    @sdk.track('u', 'a')
    @sdk.time('u', 'job').end
    @sdk.capture_error(RuntimeError.new('oops'))
    @sdk.flush
    assert_fields %w[a $timing $error]
  end

  def assert_fields(names)
    events = batch['events']
    assert_equal(names, events.map { |event| event['event'] })
    events.each { |event| assert_equal OPTIONS.values, event['props'].values_at(*FIELDS) }
  end

  def test_production
    start(environment: 'production')
    @client.track('a')
    @client.time('job')
    @client.time_end('job')
    @client.capture_error(RuntimeError.new('oops'))
    @client.flush
    assert_production_fields(batch['events'])
  end

  def assert_production_fields(events)
    assert_equal(%w[a $timing $error], events.map { |event| event['event'] })
    events.each { |event| assert_empty event['props'].slice('$release', '$update_id') }
    assert_equal([nil, nil, 'production'], events.map { |event| event.dig('props', '$environment') })
  end

  def test_server_error_scope
    server(**OPTIONS)
    scope = FIELDS.zip(%w[scope u2 preview]).to_h
    @sdk.context('u', scope).capture_error(RuntimeError.new('oops'))
    @sdk.flush
    assert_equal scope, batch['events'].first['props'].slice(*FIELDS)
  end

  def test_server_error_default_environment
    server
    @sdk.capture_error(RuntimeError.new('oops'))
    @sdk.flush
    assert_equal 'production', batch['events'].first.dig('props', '$environment')
  end

  def test_device_override
    start(**OPTIONS)
    @client.track('a', { '$release' => 'mine' })
    @client.flush
    assert_equal 'mine', batch['events'].first.dig('props', '$release')
  end

  def test_server_overrides
    server(**OPTIONS)
    context = @sdk.context('u', { '$release' => 'scope' })
    context.track('a')
    context.track('b', { '$release' => 'mine' })
    @sdk.flush
    assert_equal(%w[scope mine], batch['events'].map { |event| event.dig('props', '$release') })
  end
end
