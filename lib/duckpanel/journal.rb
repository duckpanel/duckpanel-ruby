# frozen_string_literal: true

module Duckpanel
  # Sequence numbers belong to one locked snapshot, never to the whole project.
  class Journal
    def initialize(path, logger)
      @path = "#{path}.journal"
      @logger = logger
      @seq = 0
    end

    attr_reader :seq

    def append(event)
      @seq += 1
      line = JSON.generate(seq: @seq, event: event) << "\n"
      File.open(@path, 'ab', 0o600) { |file| file.write(line) }
    rescue StandardError
      @logger.call('duckpanel: cannot save state') unless @failed
      @failed = true
    end

    def truncate
      File.truncate(@path, 0) if File.exist?(@path)
    end

    def replay(state)
      @seq = state.fetch('journal_seq', 0)
      return unless File.exist?(@path)

      each_complete_line do |line|
        entry = parse(line)
        next unless entry && entry['seq'] > @seq

        @seq = entry['seq']
        (state['events'] ||= []) << entry['event']
      end
    rescue SystemCallError, IOError
      @logger.call('duckpanel: cannot read journal')
    end

    private

    def each_complete_line
      File.foreach(@path, mode: 'rb') do |line|
        unless line.end_with?("\n")
          File.truncate(@path, File.size(@path) - line.bytesize)
          break
        end

        yield line
      end
    end

    def parse(line)
      entry = JSON.parse(line)
      return entry if valid?(entry)

      unreadable
    rescue JSON::ParserError
      unreadable
    end

    def unreadable
      @logger.call('duckpanel: unreadable journal entry') unless @warned
      @warned = true
      nil
    end

    def valid?(entry)
      entry.is_a?(Hash) && entry['seq'].is_a?(Integer) && entry['seq'].positive? &&
        valid_event?(entry['event'])
    end

    def valid_event?(item)
      item.is_a?(Hash) && item['event'].is_a?(String) && !item['event'].empty? &&
        item['time'].is_a?(Integer) && item['distinct_id'].is_a?(String) &&
        item['props'].is_a?(Hash) && item.fetch('ttl_days', 0).is_a?(Integer)
    end
  end
end
