# frozen_string_literal: true

require 'json'
require 'duckpanel'

$stdout.sync = true
SERVER = Duckpanel::ServerClient
@handles = {}
@timers = {}
@now = 0.0

def emit(**message)
  $stdout.write("#{JSON.generate(message)}\n")
end

emit(hello: { sdk: Duckpanel::SDK_NAME, version: Duckpanel::VERSION, contract: '1.3',
              capabilities: %w[server context signals gzip exceptions instances await_flush release_on_events groups],
              skips: {} })

def SERVER.warn(message)
  emit(warning: message)
end

def initialize_client(command)
  options = command.fetch('options', {}).transform_keys(&:to_sym)
  options[:flush_interval] = options.delete(:flush_interval_ms) / 1000.0 if options.key?(:flush_interval_ms)
  SERVER.init(command['key'], **options,
              monotonic_clock: -> { @now },
              logger: ->(message) { emit(warning: message) })
end

def context_handle(command)
  context = SERVER.context(command['distinct_id'], command.fetch('props', {}))
  return unless context

  handle = @handles.size.to_s
  @handles[handle] = context
  handle
end

def dispatch(command, method, *args, **options)
  context = command['context']
  handle = context.is_a?(String) ? @handles.fetch(context) : nil
  if handle || method == :capture_error
    options[:distinct_id] = command['distinct_id'] if command.key?('distinct_id')
  else
    args.unshift(command['distinct_id'])
  end
  (handle || SERVER).public_send(method, *args, **options)
end

COMMANDS = {
  'init' => method(:initialize_client),
  'context' => method(:context_handle),
  'clock' => ->(c) { @now += c['advance_ms'] },
  'time' => lambda { |c|
    handle = @timers.size.to_s
    @timers[handle] = dispatch(c, :time, c['name'])
    handle
  },
  'time_end' => ->(c) { @timers.fetch(c['timer']).end(c['props']) },
  'group' => ->(c) { SERVER.group(c['distinct_id'], c['type'], c['group_id'], c['props']) },
  'track' => lambda { |c|
    options = c.fetch('options', {}).merge(c)
    dispatch(options, :track, c['event'], c.fetch('props', {}),
             **options.slice('time', 'ttl', 'groups').transform_keys(&:to_sym))
  },
  'set' => ->(c) { dispatch(c, :set_user_properties, c['props']) },
  'set_once' => ->(c) { dispatch(c, :set_once, c['props']) },
  'add' => ->(c) { c['props'].each { |name, by| dispatch(c, :increment, name, by) } },
  'capture_error' => lambda { |c|
    data = c['context'].is_a?(Hash) ? c['context'] : {}
    dispatch(c, :capture_error, RuntimeError.new(c['message']), context: data)
  },
  'flush' => ->(_) { SERVER.flush },
  'shutdown' => ->(_) { SERVER.shutdown },
  'close' => ->(_) { SERVER.shutdown },
  'endpoint' => lambda { |c|
    args = c.key?('endpoint') ? [c['endpoint']] : []
    Duckpanel.resolve_endpoint(*args, logger: ->(message) { emit(warning: message) })
  },
  'ttl_days' => ->(c) { Duckpanel::TTL.days(c['ttl'], Time.at(c['time_ms'] / 1000.0)) }
}.freeze

def answer(line)
  command = JSON.parse(line)
  id = command['id']
  name = command['cmd']
  result = COMMANDS.fetch(name) { raise ArgumentError, "unsupported command: #{name}" }.call(command)
  value = result if %w[context time ttl_days endpoint].include?(name)
  emit(id: id, ok: true, value: value)
  name == 'close'
rescue StandardError => e
  emit(id: id, ok: false, error: e.message)
  false
end

$stdin.each_line { |line| break if answer(line) }
