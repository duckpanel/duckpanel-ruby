# frozen_string_literal: true

require_relative 'client_test'

class EndpointTest < Minitest::Test
  include LocalServer

  WARNING = 'duckpanel: invalid endpoint; expected an http(s) base URL without query or fragment'

  def test_default
    assert_equal 'https://ingest.duckpanel.io', Duckpanel::DEFAULT_ENDPOINT
    assert_equal Duckpanel::DEFAULT_ENDPOINT, Duckpanel.resolve_endpoint
    [nil, '', '   ', "\t\n"].each do |value|
      assert_equal Duckpanel::DEFAULT_ENDPOINT, Duckpanel.resolve_endpoint(value)
    end
  end

  def test_explicit
    base = 'https://ingest.acme.dev'
    assert_equal base, Duckpanel.resolve_endpoint(base)
    assert_equal base, Duckpanel.resolve_endpoint("#{base}///")
    path = 'http://localhost:8090/duckpanel'
    assert_equal path, Duckpanel.resolve_endpoint("#{path}/")
  end

  def test_invalid
    ['ftp://x.example', 'x.example', 'https://x.example/?a=1', 'https://x.example/#f',
     42, false, {}, 'http:///path', 'https://'].each do |value|
      assert_output('', "#{WARNING}\n") { assert_nil Duckpanel.resolve_endpoint(value) }
    end
  end

  def test_corrected_endpoint
    [Duckpanel.dup, Class.new(Duckpanel::ServerClient)].each do |sdk|
      assert_nil sdk.init('key', endpoint: 'ftp://x', logger: @warnings.method(:<<))
      assert_equal WARNING, @warnings.pop
      assert_output('', /before init/) { sdk.track('ignored') }
      deliver(sdk)
    end
  end

  def deliver(sdk)
    client = sdk.init('key', endpoint: "#{@endpoint}/prefix/", storage_directory: @dir)
    sdk.is_a?(Class) ? sdk.track('id', 'sent') : sdk.track('sent')
    sdk.flush
    assert_includes request.first, 'POST /prefix/v1/batch?key=key '
    sdk.is_a?(Class) ? client.shutdown : client.close
  end
end
