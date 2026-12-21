# frozen_string_literal: true

require 'digest'
require 'fileutils'
require_relative 'journal'

module Duckpanel
  # One locked snapshot per active client, scoped to the project.
  class Storage
    def initialize(directory, key, logger)
      @logger = logger
      @directory = directory
      @prefix = Digest::SHA256.hexdigest(key)
      @path = File.join(directory, "#{@prefix}.#{SecureRandom.uuid}.json")
      @journal = Journal.new(@path, logger)
      @adopted = []
    end

    def load(&)
      Dir.glob("#{@prefix}{,.*}.json", base: @directory).each do |name|
        file = claim(File.join(@directory, name))
        next unless file

        @adopted << file
        restore(file, &)
      end
    end

    def close
      @current&.close
      @adopted.each(&:close)
    end

    def append(event)
      @journal.append(event)
    end

    def save(state)
      replace(JSON.generate(state.merge(journal_seq: @journal.seq)))
      @journal.truncate
      until @adopted.empty?
        path = @adopted.first.path
        FileUtils.rm_f("#{path}.journal")
        File.unlink(path)
        @adopted.shift.close
      end
    rescue StandardError
      @logger.call('duckpanel: cannot save state')
    end

    private

    def claim(path)
      file = File.new(path, 'r+')
      return file if file.flock(File::LOCK_EX | File::LOCK_NB) && File.identical?(file, path)

      file.close
      nil
    rescue Errno::ENOENT
      nil
    rescue SystemCallError
      file&.close
      @logger.call('duckpanel: cannot lock stored state')
      nil
    end

    def restore(file)
      state = JSON.parse(file.read)
      Journal.new(file.path, @logger).replay(state)
      yield state
    rescue StandardError
      @logger.call('duckpanel: cannot read stored state; ignoring corrupt snapshot')
    end

    # Lock the replacement inode before making it visible to other clients.
    def replace(body)
      FileUtils.mkdir_p(@directory, mode: 0o700)
      file = File.new("#{@path}.tmp", 'w', 0o600)
      file.flock(File::LOCK_EX)
      file.write(body)
      file.flush
      File.rename(file.path, @path)
      @current&.close
      @current = file
    ensure
      file&.close unless file == @current
    end
  end
end
