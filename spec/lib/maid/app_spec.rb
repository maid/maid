require 'spec_helper'
require 'stringio'

# FIXME: this clobbers rspec's output in the console. out.truncate(0) flushes
# the StringIO object but fails the test. Maybe stubbing Kernel.warn and
# Kernel.info would silence the output?
# Something like spec/lib/maid/maid_spec.rb:5 and :172
def capture_stdout
  out = StringIO.new
  $stdout = out
  yield
  out.string
ensure
  $stdout = STDOUT
end

# FIXME: this clobbers rspec's output in the console. out.truncate(0) flushes
# the StringIO object but fails the test. Maybe stubbing Kernel.warn and
# Kernel.info would silence the output?
# Something like spec/lib/maid/maid_spec.rb:5 and :172
def capture_stderr
  out = StringIO.new
  $stderr = out
  yield
  out.string
ensure
  $stderr = STDERR
end

def capture_stderr_and_exit_status
  out = StringIO.new
  $stderr = out
  yield
  [out.string, 0]
rescue SystemExit => e
  [out.string, e.status]
ensure
  $stderr = STDERR
end

module Maid
  describe App, '#clean' do
    before do
      @app = App.new
      allow(@app).to receive(:maid_options)
      allow(@app).to receive(:say)

      allow(TrashMigration).to receive(:needed?).and_return(false)

      # NOTE: It's pretty important that this is stubbed, unless you want your
      # rules to be run over and over when you test!
      @maid = double('Maid')
      allow(@maid).to receive(:clean)
      allow(@maid).to receive(:log_device)
      allow(@maid).to receive(:load_rules)
      allow(Maid).to receive(:new).and_return(@maid)
    end

    it 'makes a new Maid with the options' do
      opts = { foo: 'bar' }
      allow(@app).to receive(:maid_options).and_return(opts)
      expect(Maid).to receive(:new).with(opts).and_return(@maid)
      @app.clean
    end

    it 'cleans when --force is specified' do
      expect(@maid).to receive(:clean)
      App.start(['clean', '--force'])
    end

    it 'issues deprecation notice when called without option, but still clean' do
      expect(@maid).to receive(:clean).twice
      expect(capture_stderr { App.start(['clean']) }).to match(/deprecated/)
      expect(capture_stderr { App.start(['clean', '--silent']) }).to match(/deprecated/)
    end

    it 'is not silent if not given the --silent option' do
      expect(capture_stdout { App.start(['clean', '--force']) }).not_to eq('')
    end

    it 'is silent if given the --silent option' do
      # TODO: It might even make sense to wrap `maid.clean` in `capture_stdout { ... }`
      expect(capture_stdout { App.start(['clean', '--noop', '--silent']) }).to eq('')
      expect(capture_stdout { App.start(['clean', '--force', '--silent']) }).to eq('')
    end

    it 'complains about a MISSPELLED option' do
      [
        ['clean', '--slient'],
        ['clean', '--noop', '--slient'],
      ].each do |arguments|
        message, exit_status = capture_stderr_and_exit_status { App.start(arguments) }

        expect(message).to match(/Unknown/)
        expect(exit_status).to eq(1)
      end
    end

    it 'complains about an undefined task' do
      message, exit_status = capture_stderr_and_exit_status { App.start(['rules.rb']) }

      expect(message).to match(/Could not find/)
      expect(exit_status).to eq(1)
    end
  end

  describe App, '#version' do
    before do
      @app = App.new
    end

    it 'prints out the gem version' do
      expect(@app).to receive(:say).with(VERSION)
      @app.version
    end

    it 'is mapped as --version' do
      expect(App.start(['--version'])).to eq(@app.version)
    end

    it 'exits unsuccessfully for an invalid switch' do
      message, exit_status = capture_stderr_and_exit_status { App.start(['-version']) }

      expect(message).to match(/Unknown switches "-version"/)
      expect(exit_status).to eq(1)
    end

    context 'with the "long" option' do
      before do
        # FIXME: This is ugly.  Maybe use `Maid.start(%w(version --long))` instead.

        # We can't simply stub `long?` because `options` is a frozen object.
        options = double('options', long?: true)
        @app.options = options
      end

      it 'prints out the gem version' do
        ua = 'Maid/0.0.1'
        allow(UserAgent).to receive(:value).and_return(ua)
        expect(@app).to receive(:say).with(ua)
        @app.version
      end
    end
  end

  describe App, '#maid_options' do
    before do
      @app = App.new
    end

    it 'logs to STDOUT for testing purposes when given noop' do
      opts = @app.maid_options('noop' => true)
      expect(opts[:file_options][:noop]).to be(true)
      expect(opts[:logger]).to be(false)
      expect(opts[:log_device]).to eq(STDOUT)
      expect(opts[:log_formatter].call(nil, nil, nil, 'hello')).to eq("hello\n")
    end

    it 'sets the rules path when given rules' do
      opts = @app.maid_options('rules' => 'maid_rules.rb')
      expect(opts[:rules_path]).to match(/maid_rules.rb$/)
    end

    it 'uses the log file selected for the environment' do
      allow(ENV).to receive(:fetch).and_call_original
      allow(ENV).to receive(:fetch).with('MAID_LOG_FILE', nil).and_return('~/logs/maid.log')
      expect(@app.maid_options({})[:log_device]).to eq(File.expand_path('~/logs/maid.log'))
    end

    it 'expands a relative command line path before loading rules' do
      allow(ENV).to receive(:fetch).and_call_original
      allow(ENV).to receive(:fetch).with('MAID_LOG_FILE', nil).and_return('/other.log')
      opts = @app.maid_options('log_file' => 'my logs/daily.log')
      expect(opts[:log_device]).to eq(File.expand_path('my logs/daily.log'))
    end

    it 'leaves dry run feedback on stdout even with a custom log file' do
      opts = @app.maid_options('noop' => true, 'log_file' => 'actions.log')
      expect(opts[:log_device]).to eq(STDOUT)
    end
  end

  describe App, 'logging actions' do
    before do
      allow(TrashMigration).to receive(:needed?).and_return(false)
      @maid = double('Maid', load_rules: nil, clean: nil, daemonize: nil, log_device: STDOUT)
      allow(Maid).to receive(:new).and_return(@maid)
    end

    it 'passes the selected file to the daemon' do
      App.start(%w[daemon --silent --log-file my.log])
      expect(Maid).to have_received(:new).with(log_device: File.expand_path('my.log'))
    end

    it 'can log to stdout without a status banner' do
      expect(capture_stdout { App.start(%w[clean --force --log-file -]) }).to eq('')
      expect(Maid).to have_received(:new).with(log_device: STDOUT)
    end
  end

  describe App, '#logs' do
    before do
      allow(ENV).to receive(:fetch).and_call_original
      allow(ENV).to receive(:fetch).with('MAID_LOG_FILE', nil).and_return(nil)
    end

    describe 'prints out the log' do
      before do
        @log = "A maid log\nAnother log"
        @log_file = Tempfile.new('maid log [test]')
        @log_file.write(@log)
        @log_file.close

        allow(ENV).to receive(:fetch).with('MAID_LOG_FILE', nil).and_return(@log_file.path)
      end

      after do
        @log_file.unlink unless @log_file.nil?
      end

      it 'dumps the last log entries when invoked without an option' do
        expect(capture_stdout { App.start(['logs']) }).to eq("#{@log}\n")
      end

      it 'passes the whole filename to tail as one argument' do
        app = App.new([], { tail: true })
        allow(app).to receive(:system)
        app.logs
        expect(app).to have_received(:system).with('tail', '-f', @log_file.path)
      end

      it 'prints an error when log does not exist' do
        path = @log_file.path
        @log_file.unlink
        message = "Log file #{path} does not exist.\n"

        expect(capture_stderr { App.start(['logs']) }).to eq(message)
      end

      it 'does not tail when log does not exist' do
        path = @log_file.path
        @log_file.unlink
        message = "Log file #{path} does not exist.\n"

        expect(capture_stderr { App.start(['logs', '--tail']) }).to eq(message)
      end
    end

    it 'prints out the log path' do
      ['--path', '-p'].each do |option|
        expect(capture_stdout { App.start(['logs', option]) }).to eq("#{Maid::DEFAULTS[:log_device]}\n")
      end
    end

    it 'reports the chosen path without creating a log file' do
      Dir.mktmpdir do |dir|
        path = File.join(dir, 'new log')
        expect(capture_stdout { App.start(['logs', '--log-file', path, '--path']) }).to eq("#{path}\n")
        expect(File.exist?(path)).to be(false)
      end
    end

    it 'rejects a missing option value' do
      message, status = capture_stderr_and_exit_status { App.start(%w[logs --log-file]) }
      expect(status).to eq(1)
      expect(message).to include('--log-file')
    end

    it 'explains why a stream cannot be tailed' do
      expect(capture_stderr { App.start(%w[logs --tail --log-file -]) }).to include('stdout')
    end
  end
end
