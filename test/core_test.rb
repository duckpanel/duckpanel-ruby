# frozen_string_literal: true

require 'json'
require 'minitest/autorun'
require 'duckpanel'

class CoreTest < Minitest::Test
  CONTRACT = ENV.fetch('DUCKPANEL_CONTRACT') do
    tag = File.read(File.expand_path('../CONTRACT_VERSION', __dir__)).strip
    File.expand_path("../.cache/sdk-contract-#{tag}", __dir__)
  end
  FIXTURES = File.join(CONTRACT, 'fixtures')
  WARNING = 'duckpanel: ttl must be { months, weeks, days } in whole numbers, adding up to 1 to 3650 days; ignored'

  def test_requests
    paths = Dir[File.join(FIXTURES, 'requests/*.json')]
    refute_empty paths
    paths.each { |path| check_request(JSON.parse(File.read(path))) }
  end

  def test_names
    assert valid('😀' * 255)
    refute valid('😀' * 256)
    refute valid('')
    refute valid(nil)
    refute valid('$error')
  end

  def test_binary_name_warning
    warnings = []
    refute Duckpanel::Validation.valid?("\xFF".b, {}, logger: warnings.method(:<<))
    assert_match(/duckpanel: event name/, warnings.fetch(0))
  end

  def test_merged_count
    caller_props = 252.times.to_h { |i| [i.to_s, i] }
    merged = { plan: 1, '$platform' => 'ruby', '$session_id' => 's' }.merge(caller_props)
    assert valid('open', merged)
    refute valid('open', merged.merge(extra: true))
  end

  def test_value_limits
    value = 'é' * 4095
    assert valid('open', a: value, b: value)
    refute valid('open', a: "#{value}x")
    assert valid('open', a: [{ b: [1] }])
    refute valid('open', a: [{ b: [[1]] }])
    [Float::NAN, Float::INFINITY, -Float::INFINITY].each { |n| refute valid('open', a: [n]) }
  end

  def test_utc_calendar
    cases = JSON.parse(File.read(File.join(FIXTURES, 'ttl-cases.json')))
    assert_equal 8, cases.size
    cases.each do |row|
      time = Time.at(row['time_ms'] / 1000).getlocal('-08:00')
      assert_equal row['days'], Duckpanel::TTL.days(row['ttl'], time)
    end
  end

  def test_invalid_lifetime
    [false, '1d', {}, { hours: 1 }, { days: -1 }, { days: 0 }, { days: 1.5 },
     { days: Float::NAN }, { days: 3651 }, { months: 120 }].each do |ttl|
      warnings = []
      assert_nil Duckpanel::TTL.validate(ttl, Time.utc(2026, 3, 10), logger: warnings.method(:push))
      assert_equal [WARNING], warnings
    end
  end

  def test_event_lifetime
    time = Time.utc(2026, 3, 1)
    default = Duckpanel::TTL.validate({ months: 1 }, Time.utc(2026, 2, 1))
    assert_equal 31, Duckpanel::TTL.for_event('open', time, default, { days: 32 })
    assert_equal 1, Duckpanel::TTL.for_event('open', time, default, { days: 1 })
    assert_equal 31, Duckpanel::TTL.for_event('$identify', time, default, { days: 1 })
    assert_equal 3650, Duckpanel::TTL.for_event('open', time, { months: 120 })
    assert_nil Duckpanel::TTL.for_event('open', time, nil)
  end

  private

  def valid(name, props = {})
    warnings = []
    result = Duckpanel::Validation.valid?(name, props, logger: warnings.method(:push))
    assert_match(/\Aduckpanel: /, warnings.fetch(0)) unless result
    result
  end

  def without_notes(body)
    body.reject { |key, _| key.start_with?('_') }
  end

  def check_request(body)
    body = without_notes(body)
    sdk = body.fetch('sdk')
    sdk.merge!('name' => 'ruby', 'version' => '0.1.0')
    events = body['events'].map do |item|
      Duckpanel::Wire.event(item['event'], item['time'], item['distinct_id'], item['props'], ttl_days: item['ttl_days'])
    end
    json = Duckpanel::Wire.batch(events, batch_id: body['batch_id'], dropped: sdk['dropped'])
    assert_equal body, JSON.parse(json)
  end
end
