# frozen_string_literal: true

require_relative 'identity_test'

class GroupsTest < Minitest::Test
  include IdentityFixture

  COMPANY = { 'company' => 'acme' }.freeze

  def event_props(*names)
    items = events
    assert_equal(names, items.map { |item| item['event'] })
    items.map { |item| item['props'] }
  end

  def test_groups
    start
    @client.track('before')
    assert_nil @client.group('company', 'acme', plan: 'pro')
    @client.group('team', 't1')
    @client.track('both')
    before, set, both = event_props('before', '$group_set', 'both')
    refute before.key?('$groups')
    assert_equal ['company', 'acme', { 'plan' => 'pro' }, COMPANY],
                 set.values_at('$group_type', '$group_id', '$set', '$groups')
    assert_equal COMPANY.merge('team' => 't1'), both['$groups']
  end

  def restart_with_company
    start
    @client.group('company', 'acme')
    @client.group('team', 't1')
    @client.group('team', nil)
    @client.close
    start
  end

  def test_restart_and_reset
    restart_with_company
    @client.track('after')
    @client.capture_error(RuntimeError.new('oops'))
    @client.reset
    @client.track('reset')
    items = events
    assert_equal(%w[after $error reset], items.map { |item| item['event'] })
    assert_equal([COMPANY, COMPANY, nil], items.map { |item| item.dig('props', '$groups') })
  end

  def reject_group(type, id, props = { plan: 'pro' })
    count = @warnings.size
    @client.group(type, id, props)
    assert_operator @warnings.size, :>, count
  end

  def test_limits
    start
    reject_group('Company', 'acme')
    groups = %w[a b c d e].zip(%w[1 2 3 4 5]).to_h
    groups.each { |type, id| @client.group(type, id) }
    reject_group('a', '')
    reject_group('a', 'x' * 256)
    reject_group('sixth', 'acme')
    reject_group('a', 'acme', [])
    @client.track('unchanged')
    assert_equal groups, event_props('unchanged').first['$groups']
  end

  def test_invalid_properties_preserve_saved_groups
    start
    @client.group('company', 'acme')
    reject_group('company', 'other', { plan: 'x' * 8193 })
    @client.close
    start
    @client.track('after')
    assert_equal COMPANY, event_props('after').first['$groups']
  end

  def test_consent
    start
    @client.group('company', 'acme')
    @client.opt_out
    @client.group('company', 'other', {})
    @client.opt_in
    @client.track('after')
    assert_equal([COMPANY], events.map { |item| item.dig('props', '$groups') })
  end

  def test_group_set_and_timing
    start
    @client.register(color: 'red')
    @client.screen('Shop')
    @client.group('company', 'acme', {})
    @client.time('load')
    @client.time_end('load')
    set, timing = event_props('$group_set', '$timing')
    keys = %w[color $screen_name $groups]
    assert_equal ['red', 'Shop', COMPANY, true], set.values_at(*keys, '$session_start')
    assert_empty timing.keys & keys
  end

  def test_group_set_refused
    start
    @client.track('$group_set', { '$group_type' => 'company', '$group_id' => 'acme', '$set' => {} })
    refute_empty @warnings
    @client.track('valid')
    assert_equal(['valid'], events.map { |item| item['event'] })
  end

  def test_corrupt_groups
    start
    @client.close
    path = Dir[File.join(@dir, '*.json')].first
    File.write(path, JSON.generate(JSON.load_file(path).merge('groups' => 'bad')))
    start
    @client.track('after')
    refute events.first['props'].key?('$groups')
  end
end
