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

  describe '--agents' do
    let(:instructions) { File.read(File.expand_path('../../../../README.md', __dir__))[/^  ```markdown\n(.*?)^  ```/m, 1].gsub(/^  /, '') }

    it "creates AGENTS.md with the README's instructions" do
      generate('ruby2html:install', '--agents')
      expect(read('AGENTS.md')).to eq(instructions)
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
