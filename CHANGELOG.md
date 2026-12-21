# Changelog

## 0.1.0 (2026-12-21)

- Supports contract 1.2. The endpoint is optional and defaults to the hosted service. An invalid explicit endpoint leaves the client uninitialised.
- Tracks events, manages user identity and persisted consent, supports event lifetimes and reports exceptions.
- Uses a disk-backed queue with per-process journals, background delivery, gzip compression, retries and recovery after process exit or fork.
- Provides an in-memory server client with request contexts, error reporting and graceful shutdown.
