# frozen_string_literal: true

require_relative 'error_report'
require_relative 'error_limiter'

module Duckpanel
  # capture_errors controls automatic handlers only. Manual reports remain available.
  module ErrorCapture
    def capture_error(exception, context = {})
      trail, snapshot, screen = synchronize { [@trail, @trail.dup, @screen] unless @out }
      return unless trail

      report = ErrorReport.build(exception, context, snapshot, @options)
      report['$screen_name'] = screen.dup if screen
      report = @options[:before_send].call(report) if @options[:before_send]
      submit_error(ErrorReport.normalize(report), trail) if report
    rescue StandardError => e
      warning("duckpanel: error capture failed (#{e.class})")
    end

    private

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
