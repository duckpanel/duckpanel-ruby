# frozen_string_literal: true

require_relative 'identity_test'

class ErrorTest < Minitest::Test
  include IdentityFixture

  def test_mechanism
    seen = []
    start(before_send: ->(report) { report.tap { seen << report['$mechanism'] } })
    @client.capture_error(RuntimeError.new('bad'))
    assert_equal ['exception'], seen
    assert_equal 'exception', events.first.dig('props', '$mechanism')
  end

  def test_manual
    start(capture_errors: false, release: '2+3', environment: 'development')
    @client.identify('id')
    @client.track('step', { index: 2 })
    @client.capture_error(RuntimeError.new('bad'), code: 7)
    assert(Dir["#{@dir}/**/*.json"].any? { |path| File.read(path).include?('$error_message') })
    item = events.last
    assert_equal '$error', item['event']
    check_report(item['props'])
  end

  def check_report(props)
    assert_equal ['RuntimeError', 'bad', true, false],
                 props.values_at('$error_type', '$error_message', '$handled', '$fatal')
    assert_equal %w[2+3 development], props.values_at('$release', '$environment')
    assert_equal 7, props.dig('$context', 'code')
    assert props['$platform']
    assert_equal(%w[$identify step], props['$trail'].map { |c| c['message'] })
    assert_equal 2, props.dig('$trail', 1, 'data', 'index')
  end

  def test_budget
    start
    @client.register(9.times.to_h { |i| [i, 'x' * 8000] })
    error = RuntimeError.new('界' * 3000)
    error.set_backtrace(["#{'界' * 500}:3:in 'run'"] * 110)
    @client.capture_error(error, text: 'x' * 12_000)
    check_budget(events.first['props'])
  end

  def check_budget(props)
    assert_operator JSON.generate(props).bytesize, :<=, 65_536
    refute props.key?('0')
    assert_equal '界' * 2730, props['$error_message']
    assert_equal '界' * 341, props.dig('$frames', 0, 'file')
    assert_equal 12_000, props.dig('$context', 'text').size
  end

  def test_hook_and_window
    time = Time.now
    start(clock: -> { time }, before_send: ->(r) { r.merge('$error_message' => 'edited') unless r['$context']['drop'] })
    6.times { @client.capture_error('bad', drop: true) }
    7.times { |i| @client.capture_error(i) }
    time += 60
    @client.capture_error('bad')
    assert_equal([0, 0, 0, 0, 0, 2], events.map { |e| e.dig('props', '$repeats') })
  end

  def test_consent
    calls = []
    start(before_send: ->(report) { report.tap { calls << true } })
    @client.opt_out
    @client.capture_error('hidden')
    @client.opt_in
    @client.capture_error('visible')
    assert_equal 1, calls.size
    assert_empty events.first.dig('props', '$trail')
  end

  def test_capacity
    limiter = Duckpanel::ErrorLimiter.new
    1000.times { |i| limiter.admit(i, 0) }
    limiter.admit(0, 1)
    assert_equal 0, limiter.admit(1000, 2)
    keys = limiter.instance_variable_get(:@keys)
    assert_equal 1000, keys.size
    refute keys.key?(1)
    limiter.admit(1001, 60)
    assert_equal [0, 1000, 1001], keys.keys
  end
end

class ErrorFrameTest < Minitest::Test
  include IdentityFixture

  FILE_NAME = 'test/error_test.rb'
  def test_capture_sites
    sdk = Duckpanel.dup
    @client = sdk.init('key', storage_directory: @dir, endpoint: @endpoint)
    line = __LINE__ + 1
    @client.capture_error(RuntimeError.new('direct'))
    sdk.capture_error(RuntimeError.new('module'))
    assert_equal([[FILE_NAME, line, true], [FILE_NAME, line + 1, true]], events.map { |item| top_frame(item) })
  end

  def test_raise_site
    start
    line = __LINE__ + 1
    raise 'raised'
  rescue RuntimeError => e
    @client.capture_error(e)
    assert_equal [FILE_NAME, line, true], top_frame(events.first)
  end

  def top_frame(item)
    item.dig('props', '$frames', 0)&.values_at('file', 'line', 'in_app')
  end
end

class FrameFileTest < Minitest::Test
  include IdentityFixture

  def test_device_frames
    start
    error = assert_raises(RuntimeError) { raise 'oops' }
    error.set_backtrace([error.backtrace.first, '/opt/gems/pkg/lib/a.rb:4', '/tmp/:5'])
    @client.capture_error(error)
    frames = events.first.dig('props', '$frames')
    files = frames.take(2).map { |f| f.values_at('file', 'in_app') }
    assert_equal [['test/error_test.rb', true], ['/a.rb', false]], files
    refute_includes frames[2], 'file'
  end

  def test_short_file_roots
    roots = %w[/Users/x/app /Users/x/app/gems/pkg]
    assert_equal 'lib/foo.rb', Duckpanel::ErrorReport.short_file('/Users/x/app/lib/foo.rb', roots)
    assert_equal 'lib/a.rb', Duckpanel::ErrorReport.short_file('/Users/x/app/gems/pkg/lib/a.rb', roots)
    assert_equal '/foo.rb', Duckpanel::ErrorReport.short_file('/Users/x/apple/lib/foo.rb', roots)
    assert_equal '/a.rb', Duckpanel::ErrorReport.short_file('/Users/x/app/../private/a.rb', roots)
  end

  def test_short_file_fallback
    ['C:\Users\x\a.rb', 'C:/Users/x/a.rb', '\\\\host\share\a.rb', '../lib/a.rb',
     'file:///tmp/a.rb?x=1#y'].each do |path|
      assert_equal '/a.rb', Duckpanel::ErrorReport.short_file(path, [])
    end
    assert_nil Duckpanel::ErrorReport.short_file('/tmp/', [])
    assert_nil Duckpanel::ErrorReport.short_file('C:\\tmp\\', [])
  end

  def test_short_file_names
    %w[lib/foo.rb http://example.org/a https://example.org/b (eval) (irb) <internal:kernel>].each do |name|
      assert_equal name, Duckpanel::ErrorReport.short_file(name, [])
    end
    assert_equal '(eval at /a.rb:12)', Duckpanel::ErrorReport.short_file('(eval at /tmp/a.rb:12)', [])
  end
end

class FrameRootTest < Minitest::Test
  include IdentityFixture

  def test_unsafe_roots
    original = Dir.method(:home)
    Dir.define_singleton_method(:home) { '/Users/group/x' }
    path = '/Users/bob/app/x.rb'
    assert_equal '/x.rb', Duckpanel::ErrorReport.short_file(path, ['/Users'])
    ['', '/', '/Users/group', '/Users/group/x'].each do |root|
      assert_equal '/x.rb', Duckpanel::ErrorReport.short_file('/Users/group/x/app/x.rb', [root])
    end
  ensure
    Dir.define_singleton_method(:home, original)
  end

  def test_missing_gemfile
    start
    original = Bundler.method(:root)
    Bundler.define_singleton_method(:root) { raise Bundler::GemfileNotFound }
    error = assert_raises(RuntimeError) { raise 'oops' }
    @client.capture_error(error)
    assert_equal '/error_test.rb', events.dig(0, 'props', '$frames', 0, 'file')
  ensure
    Bundler.define_singleton_method(:root, original)
  end
end
