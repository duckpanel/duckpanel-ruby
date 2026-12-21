# frozen_string_literal: true

require 'json'
require 'securerandom'

module Duckpanel
  # Build an event and serialize each batch once for retries.
  module Wire
    module_function

    def event(name, time_ms, distinct_id, props, ttl_days: nil)
      { 'event' => name, 'time' => time_ms, 'distinct_id' => distinct_id, 'props' => props,
        'ttl_days' => ttl_days }.compact
    end

    def batch(events, batch_id: SecureRandom.uuid, dropped: nil)
      sdk = { name: SDK_NAME, version: VERSION }
      sdk[:dropped] = dropped if dropped&.positive?
      JSON.generate(batch_id: batch_id, sdk: sdk, events: events)
    end
  end
end
