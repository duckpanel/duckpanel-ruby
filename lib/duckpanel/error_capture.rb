# frozen_string_literal: true

require_relative 'error_report'
require_relative 'error_limiter'

module Duckpanel
  # Manual and uncaught errors share the same reporting path.
  module ErrorCapture
    def capture_error(exception, context = {})
      report_error(exception, context, fatal: false)
    end

    private

    def uncaught(error, context = {})
      report_error(error, context, fatal: true) if error.is_a?(StandardError)
    end

    def app_root
      Bundler.root if defined?(Bundler)
    rescue StandardError
      nil
    end

    def frame_roots
      [app_root, *Gem.loaded_specs.values.map(&:full_gem_path)].compact.filter_map do |dir|
        File.expand_path(dir) unless dir.to_s.empty?
      end
    rescue StandardError
      []
    end

    def device_report(exception, context, snapshot)
      ErrorReport.build(exception, context, snapshot, @options, roots: frame_roots)
    end

    def report_error(exception, context, fatal:)
      trail, snapshot, screen = synchronize { [@trail, @trail.dup, @screen] unless @out }
      return unless trail

      report = device_report(exception, context, snapshot)
      report.merge!('$handled' => !fatal, '$fatal' => fatal)
      report['$screen_name'] = screen.dup if screen
      callback = @options[:before_send]
      report = callback.call(report) if callback
      submit_error(ErrorReport.normalize(report), trail) if report
    rescue StandardError => e
      warning("duckpanel: error capture failed (#{e.class})")
    end

    # Reset, consent changes and fork all replace the trail while the hook runs.
    def submit_error(report, trail)
      synchronize do
        next if @out || !trail.equal?(@trail)

        queued = enqueue('$error', nil, nil) do |session, time|
          repeats = @limiter.admit(ErrorReport.fingerprint(report), time)
          next unless repeats

          report['$repeats'] = repeats
          ErrorReport.budget(report, @auto.merge('$session_id' => session), @super_props)
        end
        save if queued
      end
    end
  end
end
