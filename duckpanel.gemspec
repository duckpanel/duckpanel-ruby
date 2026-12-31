# frozen_string_literal: true

require_relative 'lib/duckpanel/version'

Gem::Specification.new do |spec|
  spec.name = 'duckpanel'
  spec.version = Duckpanel::VERSION
  spec.authors = ['duckpanel']
  spec.summary = 'Duckpanel analytics SDK for Ruby'
  spec.description = 'Capture analytics events from Ruby applications with Duckpanel device and server clients.'
  spec.homepage = 'https://duckpanel.io'
  spec.metadata['homepage_uri'] = spec.homepage
  spec.metadata['source_code_uri'] = 'https://github.com/duckpanel/duckpanel-ruby/'
  spec.metadata['changelog_uri'] = 'https://github.com/duckpanel/duckpanel-ruby/blob/main/CHANGELOG.md'
  spec.license = 'MIT'
  spec.required_ruby_version = '>= 3.1'
  spec.metadata['allowed_push_host'] = 'https://invalid.invalid'
  spec.metadata['rubygems_mfa_required'] = 'true'
  spec.files = Dir['lib/**/*.rb', 'LICENSE', 'README.md', 'CHANGELOG.md']
end
