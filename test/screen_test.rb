# frozen_string_literal: true

require_relative 'identity_test'

class RouteNameTest < Minitest::Test
  def test_routes_before_init
    routes = {
      '/orders/8841' => '/orders/*', '/orders/8841?tab=items' => '/orders/*',
      '/docs/v1/intro#top' => '/docs/v1/intro', '/settings/profile' => '/settings/profile',
      '/u/3f2a9c1e-8b7d-4c6a-9e5f-1a2b3c4d5e6f/edit' => '/u/*/edit',
      '/blog/2024/12/my-post' => '/blog/*/*/my-post', '/level_1' => '/level_1', '/' => '/'
    }
    routes.each { |route, expected| assert_equal expected, Duckpanel.route_name(route) }
  end

  def test_segments
    assert_equal '*', Duckpanel.route_name('abcDEF123456ghiJKL')
    assert_equal '//*/', Duckpanel.route_name('//deadbeef1234/')
    assert_equal '/', Duckpanel.route_name(nil)
    %w[deadbeefcafe report-2024 v1 ١٢٣].each { |part| assert_equal part, Duckpanel.route_name(part) }
  end

  def test_facade
    assert_output(nil, "duckpanel: screen before init is ignored\n") { Duckpanel.screen('Home') }
  end
end

class ScreenTest < Minitest::Test
  include IdentityFixture

  def report
    @client.capture_error(RuntimeError.new('oops'))
    events.last.fetch('props')
  end

  def test_screen
    start(clock: -> { Time.at(100) }, before_send: ->(props) { props.tap { @seen = props['$screen_name'] } })
    assert_nil @client.screen('Order 8841')
    props = report
    assert_equal 'Order 8841', @seen
    assert_equal 'Order 8841', props['$screen_name']
    assert_equal [{ 't' => 100_000, 'kind' => 'screen', 'message' => 'Order 8841' }], props['$trail']
  end

  def test_screen_when_queued
    start
    @client.track('a')
    @client.screen('Shop')
    @client.track('b')
    @client.screen('Cart')
    @client.track('c')
    @client.identify('user')

    first, *rest = events
    refute first['props'].key?('$screen_name')
    assert_equal(%w[Shop Cart Cart], rest.map { |event| event.dig('props', '$screen_name') })
  end

  def test_screen_override_and_timing
    start
    @client.screen('Shop')
    @client.track('a', { '$screen_name' => 'x' })
    @client.time('load')
    @client.time_end('load')

    tracked, timing = events
    assert_equal 'x', tracked['props']['$screen_name']
    assert_equal '$timing', timing['event']
    refute timing['props'].key?('$screen_name')
  end

  def test_no_screen
    start
    refute report.key?('$screen_name')
  end

  def test_truncation
    start
    @client.screen('x' * 300)
    assert_equal ['duckpanel: screen name cut to 200 characters'], @warnings
    assert_equal 'x' * 200, report['$screen_name']
  end

  def test_invalid_names
    start
    @client.screen('🦆' * 200)
    ['', nil, "\xFF"].each { |name| @client.screen(name) }
    assert_equal ['duckpanel: screen name required'] * 3, @warnings
    assert_equal '🦆' * 200, report['$screen_name']
  end

  def test_reset_and_consent
    start
    @client.screen('Home')
    @client.reset
    @client.opt_out
    @client.opt_in
    assert_equal 'Home', report['$screen_name']
  end

  def test_opted_out
    start
    @client.opt_out
    @client.screen('Home')
    assert_empty trail
    @client.opt_in
    assert_equal 'Home', report['$screen_name']
  end

  def test_cap
    start
    101.times { |i| @client.screen(i.to_s) }
    assert_equal (1..100).map(&:to_s), trail
  end
end
