# frozen_string_literal: true

module Duckpanel
  # Device frame paths are shortened before the application hook runs.
  module ErrorReport
    module_function

    def short_file(path, roots)
      case path
      when /\Ahttps?:/i then path
      when /\A\(eval at (.+):(\d+)\)\z/
        source, line = Regexp.last_match.captures
        short_file(source, roots)&.then { |file| "(eval at #{file}:#{line})" }
      when /\Afile:/i then short_path(path.sub(/\Afile:/i, '/').sub(/[?#].*/, ''), [])
      else short_path(path, roots)
      end
    end

    def short_path(path, roots)
      name = path.tr('\\', '/')
      return if name.end_with?('/')

      unless name.split('/').include?('..')
        return path unless name.match?(%r{\A(?:/|[a-z]:/)}i)

        root = matching_root(name, roots)
        return name.delete_prefix("#{root}/") if root
      end
      "/#{name.split('/').last}"
    end

    def matching_root(name, roots)
      home = home_directory
      (roots - ['', '/', home]).select do |dir|
        next if home&.start_with?("#{dir}/")

        name.start_with?("#{dir}/")
      end.max_by(&:length)
    end

    def home_directory
      Dir.home
    rescue StandardError
      nil
    end
  end
end
