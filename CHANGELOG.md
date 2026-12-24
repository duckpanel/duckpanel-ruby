# Changelog

## Unreleased

- Device error frames now send the path relative to the app or gem root when possible and otherwise only the file name instead of the full on-disk path sent in 0.1.0, while server clients still send the full path.
- The server client adds `time` and `Timer#end` (contract 1.3, C-SRV-11), refuses performance event names in `track` and sends `$mechanism` in error reports.
- The device client adds `time`, `time_end`, `screen` and `route_name`. Error reports include `$mechanism` and, when available, `$screen_name`. The client accepts `performance` and `performance_sample_rate` and reserves performance event names in `track`.
- On the device client, `capture_errors: true` was accepted and ignored in 0.1.0; it now reports the uncaught error that ends the process, so an app that already passes it starts sending those errors after upgrading.

## 0.1.0 (2026-12-21)

- Supports contract 1.2. The endpoint is optional and defaults to the hosted service. An invalid explicit endpoint leaves the client uninitialised.
- Tracks events, manages user identity and persisted consent, supports event lifetimes and reports exceptions.
- Uses a disk-backed queue with per-process journals, background delivery, gzip compression, retries and recovery after process exit or fork.
- Provides an in-memory server client with request contexts, error reporting and graceful shutdown.
