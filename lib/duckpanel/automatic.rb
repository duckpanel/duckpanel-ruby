# frozen_string_literal: true

require 'etc'
require 'rbconfig'

module Duckpanel
  # Ruby exposes the host OS but has no standard application version.
  module Automatic
    module_function

    def properties(version)
      { '$platform' => platform, '$os' => platform, '$os_version' => Etc.uname[:release],
        '$locale' => locale, '$app_version' => version }.compact
    end

    def release(options)
      fields = { '$release' => options[:release], '$update_id' => options[:update_id],
                 '$environment' => options[:environment] }
      fields.delete('$environment') if fields['$environment'] == 'production'
      fields.select { |_, value| value.is_a?(String) && !value.empty? }
    end

    def platform
      case RbConfig::CONFIG['host_os']
      when /android/ then 'android'
      when /ios/ then 'ios'
      when /darwin/ then 'macos'
      when /linux/ then 'linux'
      when /mingw|mswin|cygwin/ then 'windows'
      else RUBY_ENGINE.downcase
      end
    end

    def locale
      value = ENV.values_at('LC_ALL', 'LC_MESSAGES', 'LANG').find { |s| s && !s.empty? }
      tag = value.to_s.split(/[.@]/).first.to_s.tr('_', '-')
      tag if tag.match?(/\A[a-z]{2,3}(?:-[a-z]{4})?(?:-[a-z]{2}|-\d{3})?\z/i)
    end
  end
end
