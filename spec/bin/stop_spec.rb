# frozen_string_literal: true

require 'fileutils'
require 'open3'
require 'tmpdir'

# The real script in an empty project, with `sleep` under Puma's process title as the server.
RSpec.describe 'bin/stop' do
  let(:project) { File.realpath(Dir.mktmpdir('bin-stop')) }
  let(:elsewhere) { File.realpath(Dir.mktmpdir('another-checkout')) }

  before do
    FileUtils.mkdir_p([File.join(project, 'bin'), File.join(project, 'tmp/pids')])
    FileUtils.cp(File.expand_path('../../bin/stop', __dir__), File.join(project, 'bin'))
  end

  after do
    @processes&.each do |waiter|
      Process.kill('KILL', waiter.pid)
      waiter.value
    rescue Errno::ESRCH
      nil # stopped by the script
    end
    FileUtils.rm_rf([project, elsewhere])
  end

  # Starts a process with this title in a directory and writes its pid where Rails does.
  def start(title, dir)
    # exec -a: the title is only in place once the shell has become `sleep`.
    pid = Process.spawn('bash', '-c', 'exec -a "$0" sleep 60', title, chdir: dir)
    sleep 0.02 until `ps -o args= -p #{pid}`.start_with?(title)
    File.write(File.join(project, 'tmp/pids/server.pid'), pid.to_s)
    Process.detach(pid).tap { |waiter| (@processes ||= []) << waiter }
  end

  def stop
    out, status = Open3.capture2e(File.join(project, 'bin/stop'))
    expect(status).to be_success, out
    out
  end

  it 'stops the server of this checkout, also while it boots' do
    ['puma 8.1.3 (tcp://localhost:3000) [app]', 'ruby bin/rails server', '/opt/ruby/bin/ruby --yjit bin/rails s -p 4000'].each do |title|
      server = start(title, project)

      expect(stop).to include('stopped')
      expect(server.value.termsig).to eq(Signal.list['TERM'])
    end
  end

  it 'leaves the process alone that has the pid of a server long gone' do
    [
      ['puma 8.1.3 (tcp://localhost:3000) [app]', elsewhere],
      ['ruby bin/rails console', project],
      ['ruby bin/rails runner server.rb', project],
      ['ruby bin/rails runner puts "rails server ready"', project],
      ['vim config/puma.rb', project]
    ].each do |title, dir|
      other = start(title, dir)

      expect(stop).to include('no server is running')
      expect(other).to be_alive
    end
  end

  it 'has nothing to do without a pid file' do
    expect(stop).to include('no server is running')
  end
end
