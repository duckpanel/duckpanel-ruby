# frozen_string_literal: true

require 'net/http'
require 'stringio'
require 'timeout'
require 'zlib'

module Duckpanel
  # A single attempt. The worker schedules retries.
  class Transport
    def initialize(endpoint, key, timeout)
      @uri = URI("#{endpoint}/v1/batch?#{URI.encode_www_form(key: key)}")
      @timeout = timeout
    end

    def retry?(body)
      Timeout.timeout(@timeout) do
        status = post(body)
        status == 429 || status.between?(500, 599)
      end
    rescue StandardError
      true
    end

    private

    def compress(body)
      buffer = StringIO.new
      Zlib::GzipWriter.wrap(buffer) do |writer|
        writer.mtime = 0 # Retries must have identical bytes, including the gzip header.
        writer.write(body)
      end
      buffer.string
    end

    def post(body)
      headers = { 'Content-Type' => 'application/json', 'Content-Encoding' => 'gzip' }
      Net::HTTP.start(@uri.host, @uri.port, use_ssl: @uri.scheme == 'https',
                                            open_timeout: @timeout, read_timeout: @timeout,
                                            write_timeout: @timeout) do |http|
        http.post(@uri.request_uri, compress(body), headers).code.to_i
      end
    end
  end
end
