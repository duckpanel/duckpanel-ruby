# frozen_string_literal: true

require_relative 'server_context'
require_relative 'server_facade'
require_relative 'server_lifecycle'
require_relative 'server_timer'

module Duckpanel
  # Server accounts apply to one event only.
  module ServerEvents
    DEVICE = %w[$session_id $os $os_version $locale $screen $device_model $browser].freeze

    def track(id = nil, event = nil, props = {}, **options)
      synchronize do
        next unless valid_id?(id)

        record(id, event, props, options)
      end
    end

    def group(id = nil, type = nil, group_id = nil, properties = nil) # rubocop:disable Metrics/ParameterLists
      synchronize do
        next unless valid_id?(id)

        reason = group_id.nil? ? 'invalid group id' : Groups.problem(type, group_id, properties)
        next warning("duckpanel: #{reason}; group ignored") if reason
        next unless properties

        fields = { '$group_type' => type, '$group_id' => group_id, '$set' => properties }
        record(id, '$group_set', fields, {}, sdk: true)
      end
      nil
    end

    private

    def record(id, event, props, options, sdk: false)
      merged = @defaults.merge(@automatic, options.fetch(:scope, {}), props.transform_keys(&:to_s)).except(*DEVICE)
      merged = Validation.drop_reserved(merged, method(:warning))
      add_groups(merged, options[:groups])
      return unless Validation.valid?(event, merged, logger: method(:warning), sdk: sdk)

      time = options[:time]
      enqueue(id, event, merged, time.nil? ? @clock.call : Time.at(0, time, :millisecond), options[:ttl])
    end

    def add_groups(props, groups)
      return if groups.nil?

      groups = groups.transform_keys(&:to_s) if groups.is_a?(Hash)
      reason = Groups.map_problem(groups)
      return warning("duckpanel: #{reason}; groups ignored") if reason

      props['$groups'] = groups unless groups.empty?
    end
  end

  # One in-memory delivery queue shared by independent requests.
  class ServerClient
    extend ServerFacade
    include Settings
    extend ClientConstruction
    include Delivery
    include ServerEvents
    include ServerUpdates
    include ServerLifecycle
    include ServerTiming

    AUTOMATIC = { '$platform' => 'server', '$runtime' => 'ruby', '$runtime_version' => RUBY_VERSION }.freeze

    def initialize(key, **options)
      @options = options
      @logger = options.fetch(:logger, Kernel.method(:warn))
      configure_clocks(options)
      configure
      configure_properties
      @timeout = clamp(:shutdown_timeout_ms, 5000, 0, 60_000) / 1000.0
      @transport = Transport.new(options[:endpoint], key, options.fetch(:request_timeout, 30))
      @mutex = Mutex.new
      start
      ServerLifecycle.add(self)
    end

    def context(id = nil, props = {})
      synchronize { ServerContext.new(self, valid_id?(id) ? id : nil, props) }
    end

    def capture_error(error, distinct_id: '$server', context: {}, scope: {}, fatal: false)
      return unless synchronize { valid_id?(distinct_id) }

      report = ErrorReport.build(error, context, [], @options)
      report.merge!(scope.slice('$release', '$update_id', '$environment'))
      report.merge!('$fatal' => true, '$handled' => false) if fatal
      report = @options[:before_send].call(report) if @options[:before_send]
      submit_error(distinct_id, ErrorReport.normalize(report), scope) if report
    rescue StandardError => e
      warning("duckpanel: error capture failed (#{e.class})")
    end

    private

    def configure_properties
      @defaults = default_properties
      @automatic = AUTOMATIC.merge(Automatic.release(@options))
    end

    def default_properties
      JSON.parse(JSON.generate(@options.fetch(:default_props, {}))).except(*DEVICE)
    end

    def start
      @pid = Process.pid
      @changed = ConditionVariable.new
      @limiter = ErrorLimiter.new
      @outbox = Outbox.new({}, @limit)
      @tick = now + @interval
      @worker = Thread.new { deliver }
    end

    def synchronize
      @mutex.synchronize do
        if @closing
          warning('duckpanel: call ignored after shutdown')
          return
        end
        start if @pid != Process.pid
        yield
      end
    rescue StandardError => e
      warning("duckpanel: invalid input (#{e.class})")
    end

    def valid_id?(id)
      return true if id.is_a?(String) && !id.empty?

      warning('duckpanel: distinct_id must be a nonempty string')
      false
    end

    def submit_error(id, report, scope)
      synchronize do
        time = @clock.call
        repeats = @limiter.admit(ErrorReport.fingerprint(report), time)
        next unless repeats

        report.merge!('$repeats' => repeats, '$trail' => [])
        props = ErrorReport.budget(report.except(*DEVICE), @automatic.merge(scope.except(*DEVICE)), @defaults)
        next unless props

        enqueue(id, '$error', Validation.drop_reserved(props, method(:warning)), time, nil)
      end
    end

    def enqueue(id, event, props, time, ttl)
      days = TTL.for_event(event, time, @ttl, ttl, logger: method(:warning))
      item = Wire.event(event, (time.to_r * 1000).floor, id, props, ttl_days: days)
      @outbox.append(JSON.parse(JSON.generate(item)), @size)
      save unless @outbox.pending?
    end

    def save
      @changed.broadcast
    end
  end
end
