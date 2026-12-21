# frozen_string_literal: true

require 'minitest/autorun'
require 'duckpanel'

class VersionTest < Minitest::Test
  def test_sdk_identity
    assert_equal 'ruby', Duckpanel::SDK_NAME
    assert_equal '0.1.0', Duckpanel::VERSION
    assert_equal Duckpanel::VERSION, Gem::Specification.load('duckpanel.gemspec').version.to_s
  end
end
