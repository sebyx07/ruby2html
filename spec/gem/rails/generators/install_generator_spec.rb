# frozen_string_literal: true

require 'rails_helper'
require_relative 'support/generator_helper'

RSpec.describe 'ruby2html:install' do
  include GeneratorHelper

  let(:initializer) { 'config/initializers/ruby2html.rb' }
  let(:application_component) { 'app/components/application_component.rb' }

  it 'writes an initializer and an ApplicationComponent, and nothing for agents' do
    generate('ruby2html:install')
    expect(generated_files).to eq([application_component, initializer])
    expect(read(application_component)).to include("class ApplicationComponent < Ruby2html::Component\nend\n")
  end

  it 'makes ruby2html the template engine, and every option it shows exists' do
    generate('ruby2html:install')
    config = Rails::Configuration::Generators.new
    allow(Rails.application.config).to receive(:generators).and_return(config)
    middleware = Rails::Configuration::MiddlewareStackProxy.new
    allow(Rails.application.config).to receive(:middleware).and_return(middleware)
    allow(Rails.env).to receive(:development?).and_return(true)
    allow(Ruby2html).to receive(:register_output_helper)

    load path(initializer)
    expect(config.options[:rails][:template_engine]).to eq(:ruby2html)
    expect(Ruby2html).not_to have_received(:register_output_helper)

    write(initializer, read(initializer).gsub(/^# (?=(Ruby2html|Rails)\.)/, '')) # uncomment the code
    load path(initializer)
    expect(Ruby2html).to have_received(:register_output_helper).with(:icon)
    stack = middleware.merge_into(ActionDispatch::MiddlewareStack.new)
    expect(stack.map(&:klass)).to eq([Ruby2html::HtmlBeautifierMiddleware])
  end

  # They have no views but those of their mailers, and Rails sets the engine for these.
  it 'is the template engine of the mailers alone in an API-only app' do
    allow(Rails.application.config).to receive(:api_only).and_return(true)
    generate('ruby2html:install')
    config = Rails::Configuration::Generators.new
    allow(Rails.application.config).to receive(:generators).and_return(config)
    load path(initializer)
    expect(config.options[:mailer]).to eq(template_engine: :ruby2html)
    expect(config.options[:rails]).not_to include(:template_engine)
  end

  it 'explains what to do in an engine, whose generators do not read an initializer' do
    stub_const('ENGINE_PATH', '/shop/lib/shop/engine.rb')
    expect(generate('ruby2html:install')).to include('config.generators.template_engine :ruby2html', 'engine.rb')
    expect(generated_files).to be_empty
  end

  it 'changes nothing when run again, not even files edited since' do
    generate('ruby2html:install', '--agents')
    write(initializer, "# edited\n")
    write(application_component, "class ApplicationComponent < ViewComponent::Base\nend\n")
    before = generated_files.index_with { |file| read(file) }
    generate('ruby2html:install', '--agents')
    expect(generated_files.index_with { |file| read(file) }).to eq(before)
  end

  it 'keeps ApplicationComponent on destroy: components inherit from it' do
    generate('ruby2html:install')
    generate('ruby2html:install', behavior: :revoke)
    expect(generated_files).to eq([application_component])
  end

  it 'removes only its own initializer on destroy, not one the app wrote or changed' do
    write(initializer, "Ruby2html.register_output_helper :icon\n")
    generate('ruby2html:install')
    expect(generate('ruby2html:install', behavior: :revoke)).to match(%r{skip\s+config/initializers/ruby2html\.rb})
    expect(read(initializer)).to eq("Ruby2html.register_output_helper :icon\n")

    FileUtils.rm(path(initializer))
    generate('ruby2html:install')
    changed = read(initializer).sub('# Ruby2html.', 'Ruby2html.')
    write(initializer, changed)
    generate('ruby2html:install', behavior: :revoke)
    expect(read(initializer)).to eq(changed)
  end

  it 'removes its initializer from an API-only app too, and is fine without one' do
    allow(Rails.application.config).to receive(:api_only).and_return(true)
    generate('ruby2html:install')
    2.times { generate('ruby2html:install', behavior: :revoke) }
    expect(generated_files).to eq([application_component])
  end

  describe '--agents' do
    let(:instructions) { File.read(File.expand_path('../../../../README.md', __dir__))[/^  ```markdown\n(.*?)^  ```/m, 1].gsub(/^  /, '') }

    it "creates AGENTS.md with the README's instructions" do
      generate('ruby2html:install', '--agents')
      expect(read('AGENTS.md')).to eq(instructions)

      generate('ruby2html:install', '--agents', behavior: :revoke)
      expect(generated_files).not_to include('AGENTS.md')
    end

    it 'appends to the file the app has' do
      write('CLAUDE.md', "# App\n")
      generate('ruby2html:install', '--agents')
      expect(read('CLAUDE.md')).to eq("# App\n\n#{instructions}")
      expect(generated_files).not_to include('AGENTS.md')

      generate('ruby2html:install', '--agents', behavior: :revoke)
      expect(read('CLAUDE.md')).to eq("# App\n")
    end
  end
end
