# Duckpanel Ruby SDK

The official Ruby SDK for [duckpanel](https://duckpanel.io), simple and affordable product analytics.

The [device client](docs/conformance/contract-1.3.txt) and the [server client](docs/conformance/contract-1.3-server.txt) meet contract 1.3.

## Quick start

With Ruby 3.1 or later, install from RubyGems:

```sh
gem install duckpanel
```

For a Bundler project, use `bundle add duckpanel` instead.

Set `PROJECT_KEY` in your environment and initialize once at startup. With just the project key, Duckpanel sends events to `https://ingest.duckpanel.io`.

```ruby
require 'duckpanel'

Duckpanel.init(ENV.fetch('PROJECT_KEY'))
```

After successful initialization, subsequent calls return the original client.

The client stores its queue and consent in `~/.duckpanel` by default. Use `storage_directory:` to choose a writable directory.

## Self-hosting

Pass your base URL explicitly at startup. The SDK never reads the endpoint from the environment on its own. Both `Duckpanel.init` and `Duckpanel::ServerClient.init` accept `endpoint:`.

```ruby
Duckpanel.init(ENV.fetch('PROJECT_KEY'), endpoint: ENV.fetch('DUCKPANEL_ENDPOINT'))
```

Use an absolute HTTP or HTTPS URL without a query or fragment. The SDK removes trailing slashes and keeps any path prefix. It sends batches to `<base>/v1/batch?key=…`, so a base ending in `/analytics/` routes requests to `/analytics/v1/batch?key=…`.

**Check that your endpoint is nonblank.** Omitting it or passing `nil`, an empty string or only whitespace selects the hosted URL exposed by the public constant `Duckpanel::DEFAULT_ENDPOINT`.

For an invalid endpoint, the SDK warns:

```text
duckpanel: invalid endpoint; expected an http(s) base URL without query or fragment
```

The client stays uninitialised, ignores calls and sends nothing. It never falls back to the hosted default. Call `init` again with a valid endpoint to start the client.

## Track

```ruby
Duckpanel.track('export_completed', { format: 'csv', rows: 42 })
```

A worker sends batches in the background. For short-lived jobs, `Duckpanel.flush(timeout: 5)` waits up to five seconds for currently due attempts. Retries scheduled for later stay queued. The default client also flushes on normal process exit.

At initialization, set `release:`, `update_id:` and `environment:` to include `$release`, `$update_id` and a non-production `$environment` on every event, including `$timing`. Errors always include `$environment`, even in production.

The first event of each session carries `$session_start: true`. Ordinary events include the current `$screen_name` when set.

`track` rejects the SDK's reserved event names `$timing`, `$app_start`, `$screen_load`, `$web_vitals`, `$hang`, `$frame_stats`, `$network_stats` and `$group_set`.

Both clients warn and drop caller-supplied values for `$session_start`, `$groups`, `$referrer_host`, `$utm_source`, `$utm_medium`, `$utm_campaign`, `$utm_term` and `$utm_content`. This includes registered super properties, server `default_props` and context properties.

## Timings

```ruby
Duckpanel.time('import')
n = import_rows
Duckpanel.time_end('import', rows: n)
```

Timings use a monotonic clock and report whole milliseconds without super properties. Up to 100 timers can run at once. The SDK warns on misuse and drops timings over 24 hours.

## Screens

`Duckpanel.screen(name)` sends the name as given. Keep IDs out and use at most 200 characters. For paths, use `Duckpanel.screen(Duckpanel.route_name(path))`.

## Performance options

`Duckpanel.init` accepts `performance:` and `performance_sample_rate:` for compatibility with other SDKs. Ruby collects no automatic performance measurements.

## Offline storage

Each process keeps its own locked state file. Before `track` returns, it appends the queued event and its sequence number to `<state>.journal` as one compact JSON line. The first pending event sets a snapshot deadline about 100 ms later. Events tracked in that window share a snapshot.

The client saves immediately on `identify`, `register`, `reset`, opt-in, opt-out, `flush` and `close`, and whenever it builds, reschedules or removes a batch, including after delivery.

A hard kill loses no completed write. On startup, the client adopts state files from exited processes and replays only entries newer than each snapshot. After a fork, the child starts with its own queue and leaves the parent’s queue alone.

Writes reach the operating system without `fsync`. A power cut may lose about 100 ms of events, and the exact window depends on when the system writes to disk.

## Identify

```ruby
Duckpanel.identify('user_123')
Duckpanel.set_user_properties({ plan: 'pro' })
Duckpanel.reset # Start a new anonymous identity on sign-out.
```

## Groups

`Duckpanel.group(type, id, properties = nil)` remembers one ID per type across launches. Use up to five types, each 1–40 characters from `a-z`, `0-9` and `_`. IDs are strings of 1–255 characters.

Events and errors include remembered groups in `$groups`. Pass a properties hash to send `$group_set`. Pass `nil` as the ID to forget a type. `reset` forgets all groups and `opt_out` keeps them.

## Opt-out

Opting out discards queued events. A request already in flight can finish. Pass `opt_out_by_default: true` at initialization to wait for consent.

```ruby
Duckpanel.opt_out
Duckpanel.opted_out? # => true
Duckpanel.opt_in     # After consent
```

## Lifetime

Set a default at initialization. An event can shorten that lifetime. Months follow the UTC calendar, and the total must be 1 to 3,650 days.

```ruby
Duckpanel.init(ENV.fetch('PROJECT_KEY'), ttl: { months: 1 })
Duckpanel.track('preview_opened', {}, ttl: { weeks: 1 })
```

## Error capture

Device error frames now send the path relative to the app or gem root when possible and otherwise only the file name instead of the full on-disk path sent in 0.1.0, while server clients still send the full path.

Report exceptions manually. Include only context you want sent with the report.

```ruby
begin
  export_report
rescue StandardError => error
  Duckpanel.capture_error(error, { operation: 'export' })
  raise
end
```

Reports include `$mechanism: "exception"` and the current `$screen_name` when set.

The SDK sends the error message exactly as Ruby gives it. To scrub it, pass a `before_send:` callback when initializing either client, edit `report['$error_message']` in it and return the report, or return `nil` to discard the report.

Set `capture_errors: true` at initialization to report the uncaught error that ends the process. The hook ignores `Interrupt`, `SystemExit` and signals. Ruby's output and exit behavior stay the same.

## Server

Install the gem as shown in [Quick start](#quick-start). No extra dependencies are required. In Rails, initialize once and share the client across requests.

```ruby
# config/initializers/duckpanel.rb
Duckpanel::ServerClient.init(ENV.fetch('PROJECT_KEY'))

# app/controllers/exports_controller.rb
class ExportsController < ApplicationController
  def create
    Duckpanel::ServerClient.track(current_user.id.to_s, 'export_requested')
    head :accepted
  end
end
# The SDK flushes at process exit via at_exit.
```

`Duckpanel::ServerClient.init` returns the shared client. For an independent client, use `Duckpanel::ServerClient.new` with the same arguments.

### Events and profiles

Pass a nonempty string `distinct_id` first. A missing or invalid ID triggers a warning and drops the call.

```ruby
client.track('user_123', 'export_completed', { format: 'csv' })
client.set_user_properties('user_123', { plan: 'pro' })
client.set_once('user_123', { source: 'referral' })
client.increment('user_123', 'exports', 1)
```

For imports, pass `time:` to `track` in Unix milliseconds. Otherwise the client uses the server clock.

On the server, `track` refuses `$error`, `$timing`, `$app_start`, `$screen_load`, `$web_vitals`, `$hang`, `$frame_stats`, `$network_stats` and `$group_set`.

The server uses the same release fields as the device on every event, including `$timing`. Initialization options override `default_props`. Context and caller values take precedence over both.

### Groups

Pass `groups: { type => id }` to `track` to include `$groups` on that event only. The same type, ID and count limits apply as on the device. An invalid map triggers a warning and the event goes out without groups.

`client.group(distinct_id, type, id, properties)` sends `$group_set` only when you supply a properties hash. The server remembers no groups.

### Request context

Use `client.context(distinct_id, props)` or `Duckpanel::ServerClient.context(distinct_id, props)` to create a handle for one request. Concurrent handles keep their IDs and properties separate.

```ruby
handle = client.context('user_123', { format: 'csv' })
handle.track('export_requested')
handle.track('export_approved', { format: 'pdf' }, distinct_id: 'user_456')
```

An explicit `distinct_id:` overrides the bound ID for that call only. Properties merge in order from `default_props`, automatic properties, context properties and finally caller properties. Later values win.

A missing or invalid ID triggers a warning and returns a handle with no ID. Calls on that handle need an explicit `distinct_id:`, except that `capture_error` falls back to `$server`.

### Timings

```ruby
timer = client.time(user_id, 'import')
n = import_rows
timer.end(rows: n)
```

`context.time(name)` uses the bound ID. Timings use whole milliseconds from a monotonic clock and omit default and context properties. The client warns and drops timings over 24 hours. A second `end` warns and sends nothing. If the client refuses `time`, it returns a timer that does nothing.

### Error capture

```ruby
client.capture_error(error, distinct_id: 'user_123', context: { operation: 'export' })
handle.capture_error(error) # Uses the handle's ID.
```

`capture_error` uses a valid `distinct_id:` supplied on the call first, then the context handle's ID, then the fixed literal `$server` if neither is present. Automatic hooks also use `$server`. Every SDK uses the same value. The client never generates or stores it as an identity. An explicit empty or non-string ID warns and drops the report, even on a handle.

Reports include `$mechanism: "exception"` and `$trail: []`. Frames use Ruby's 1-based line numbers and omit columns because Ruby backtraces provide none. Reports default to the `production` environment. At initialization, set `environment:` and `release:` or pass a `before_send:` callback that returns the edited report or `nil` to discard it. Automatic capture is off by default. Set `capture_errors: true` to chain existing handlers. It never reports `Interrupt`, `SystemExit` or signals and leaves Ruby's exit behavior unchanged.

### Shutdown

Use `client.flush` to drain the queue while keeping the client open. At process exit, `at_exit` calls `shutdown` automatically. To stop earlier, call `client.shutdown`. It flushes pending events, waits up to `shutdown_timeout_ms` (default 5000 ms) and warns with the number of undelivered events if any remain. Values outside 0–60000 ms are clamped with a warning. Later calls warn and do nothing.

The SDK installs a SIGTERM handler only when the previous handler was `DEFAULT` or `SYSTEM_DEFAULT`. It flushes, restores the default and re-raises SIGTERM. Existing application handlers stay in place. After a fork in Puma cluster mode or Unicorn, the client detects the child's new process ID on first use and starts a separate worker there.

### Server limits

One process serves many users, so the client remembers no identity between calls. It has no `identify`, `reset`, `register`, `opt_out`, `opt_in` or sessions. It omits device metadata such as `$os`, `$locale`, `$screen` and `$session_id`. All state stays in memory. Nothing is written to disk, so unsent events are lost when the process exits.

### Conformance

- [Device report](docs/conformance/contract-1.3.txt) — contract 1.3, 65 PASS, 0 FAIL, 22 SKIP. Skips cover five headless platform cases and unsupported capabilities (native frames, app start, frames, network, hangs, exit reasons and screenshots). `web_source` and rage clicks also skip because they do not apply to Ruby.
- [Server report](docs/conformance/contract-1.3-server.txt) — contract 1.3, 49 PASS, 0 FAIL, 1 SKIP. C-SRV-8 (`per_request`) skips because Ruby runs a long-lived process with no built-in request-end hook. The background worker flushes across requests.
