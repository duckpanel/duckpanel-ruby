# frozen_string_literal: true

require_relative 'frame_file'

module Duckpanel
  # Build detached, JSON-compatible properties for the application hook.
  module ErrorReport
    module_function

    def cut(text, limit = 1024)
      text.to_s.encode('UTF-8', invalid: :replace, undef: :replace).byteslice(0, limit).scrub('')
    end

    def frame(entry, roots)
      match = entry.match(/\A(.+?):(\d+)(?::in [`'](.*)')?\z/)
      file = match ? match[1] : entry
      in_app = !file.match?(%r{<internal:|/gems/|/lib/ruby/})
      file = short_file(file, roots) if roots
      { 'file' => file && cut(file), 'function' => match && cut(match[3]), 'line' => match && match[2].to_i,
        'in_app' => in_app }.compact
    end

    SDK_PREFIX = "#{File.expand_path('..', __dir__)}/".freeze

    def frames(error, roots)
      trace = Array(error.backtrace).drop_while { |entry| entry.start_with?(SDK_PREFIX) }
      trace = caller.drop_while { |entry| entry.start_with?(SDK_PREFIX) } if trace.empty?
      trace.first(100).map { |entry| frame(entry, roots) }
    end

    def exception_fields(error, roots)
      unless error.is_a?(Exception)
        return { '$error_type' => 'NonError', '$error_message' => cut(error, 8192),
                 '$frames' => [] }
      end

      cause = error.cause
      message = cut(error.message, 8192)
      message += " (cause: #{cause.class}: #{cut(cause.message, 8192)})" if cause
      { '$error_type' => cut(error.class), '$error_message' => cut(message, 8192),
        '$frames' => frames(error, roots) }
    end

    def build(error, context, trail, options, roots: nil)
      report = exception_fields(error, roots).merge(
        '$mechanism' => 'exception',
        '$handled' => true, '$fatal' => false, '$repeats' => 0, '$trail' => trail,
        '$environment' => cut(options[:environment] || 'production')
      )
      report.merge!(Automatic.release(options).transform_values { |value| cut(value) })
      report['$context'] = copy_context(context) if context.is_a?(Hash)
      JSON.parse(JSON.generate(report.compact))
    end

    def copy_context(context)
      JSON.parse(JSON.generate(context))
    rescue JSON::JSONError, EncodingError
      nil
    end

    def normalize(edited)
      report = JSON.parse(JSON.generate(edited))
      report['$error_message'] = cut(report['$error_message'], 8192)
      report['$error_type'] = cut(report['$error_type'])
      report['$frames'] = normalize_frames(report.fetch('$frames'))
      normalize_trail(report)
    end

    def normalize_frames(frames)
      frames.first(100).map do |frame|
        frame.transform_values { |v| v.is_a?(String) ? cut(v) : v }
      end
    end

    def normalize_trail(report)
      report['$trail'] = report.fetch('$trail').last(100).select { |c| JSON.generate(c).bytesize <= 2048 }
      report.delete('$context') unless report['$context'].is_a?(Hash)
      report
    end

    def fingerprint(report)
      top = report['$frames'].find { |frame| frame['in_app'] }
      [report['$error_type'], report['$error_message'], top&.values_at('function', 'file', 'line')]
    end

    def fits?(props)
      props.size <= 255 && JSON.generate(props).bytesize <= 65_536
    end

    def budget(report, automatic, registered)
      props = automatic.merge(report)
      trim(props)
      return unless fits?(props)

      merged = registered.merge(props)
      fits?(merged) && !Validation.check_values(registered.except(*props.keys)) ? merged : props
    end

    def trim(props)
      props['$trail'].shift until props['$trail'].empty? || fits?(props)
      props['$frames'].pop until props['$frames'].empty? || fits?(props)
      props.delete('$context') unless fits?(props)
    end
  end
end
