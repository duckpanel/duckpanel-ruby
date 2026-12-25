# frozen_string_literal: true

require 'json'
require 'duckpanel'

$stdout.sync = true
hello = {
  sdk: Duckpanel::SDK_NAME,
  version: Duckpanel::VERSION,
  contract: '1.3',
  capabilities: %w[storage sync_storage gzip exceptions instances await_flush release_on_events session_start
                   screen_on_events groups],
  skips: {
    'C-PLAT-1' => 'Headless Ruby has no browser or phone metadata.',
    'C-PLAT-5' => 'Ruby has no standard host application version.',
    'C-PLAT-8' => 'Shell lifecycle notifications require native tests.',
    'C-PLAT-9' => 'Ruby has no browser page lifecycle.',
    'C-PLAT-11' => "Uncaught error hooks are covered by the SDK's own tests.",
    'C-PLAT-12' => 'The core has no console capture hook.',
    'C-PLAT-13' => 'Ruby has no browser location or engine editor signal.'
  }
}
puts JSON.generate(hello: hello)

def emit(**message)
  $stdout.write("#{JSON.generate(message)}\n")
end

# Calls before init have no client logger yet.
def Duckpanel.warn(message)
  emit(warning: message)
end

def initialize_client(command, options)
  options[:flush_interval] = options.delete(:flush_interval_ms) / 1000.0 if options.key?(:flush_interval_ms)
  @client = Duckpanel.init(command['key'], **options,
                           monotonic_clock: -> { @now },
                           storage_directory: ENV.fetch('DUCKPANEL_CONFORMANCE_STATE_DIR'),
                           logger: ->(message) { emit(warning: message) })
end

@now = 0.0

COMMANDS = {
  'init' => ->(c) { initialize_client(c, c.fetch('options', {}).transform_keys(&:to_sym)) },
  'track' => lambda { |c|
    Duckpanel.track(c['event'], c.fetch('props', {}), **c.fetch('options', {}).transform_keys(&:to_sym))
  },
  'identify' => ->(c) { Duckpanel.identify(c['user_id']) },
  'set' => ->(c) { Duckpanel.set_user_properties(c['props']) },
  'set_once' => ->(c) { Duckpanel.set_once(c['props']) },
  'add' => ->(c) { c['props'].each { |name, by| Duckpanel.increment(name, by) } },
  'register' => ->(c) { Duckpanel.register(c['props']) },
  'reset' => ->(_) { Duckpanel.reset },
  'opt_out' => ->(_) { Duckpanel.opt_out },
  'opt_in' => ->(_) { Duckpanel.opt_in },
  'has_opted_out' => ->(_) { Duckpanel.opted_out? },
  'clock' => ->(c) { @now += c['advance_ms'] },
  'time' => ->(c) { Duckpanel.time(c['name']) },
  'time_end' => ->(c) { Duckpanel.time_end(c['name'], c.fetch('props', {})) },
  'group' => ->(c) { Duckpanel.group(c['type'], c['group_id'], c['props']) },
  'screen' => ->(c) { Duckpanel.screen(c['name']) },
  'route' => ->(c) { Duckpanel.screen(Duckpanel.route_name(c['path'])) },
  'route_name' => ->(c) { Duckpanel.route_name(c['route']) },
  'capture_error' => lambda { |c|
    error = RuntimeError.new(c['message'])
    context = c.fetch('context', {})
    if c['unhandled']
      @client.send(:uncaught, error, context)
    else
      Duckpanel.capture_error(error, context)
    end
  },
  'flush' => ->(_) { Duckpanel.flush },
  'background' => ->(_) {}, # No shell notifications in the core.
  'close' => ->(_) { @client&.close },
  'endpoint' => lambda { |c|
    args = c.key?('endpoint') ? [c['endpoint']] : []
    Duckpanel.resolve_endpoint(*args, logger: ->(message) { emit(warning: message) })
  },
  'ttl_days' => ->(c) { Duckpanel::TTL.days(c['ttl'], Time.at(c['time_ms'] / 1000.0)) }
}.freeze

def answer(command)
  name = command['cmd']
  handler = COMMANDS.fetch(name) { raise ArgumentError, "Unknown command: #{name}" }
  result = handler.call(command)
  value = result if %w[has_opted_out ttl_days endpoint route_name].include?(name)
  emit(id: command['id'], ok: true, value: value)
rescue StandardError => e
  emit(id: command['id'], ok: false, error: e.message)
end

$stdin.each_line do |line|
  command = JSON.parse(line)
  answer(command)
  break if command['cmd'] == 'close'
end
