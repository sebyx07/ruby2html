# frozen_string_literal: true

require 'rails_helper'
require 'minitest'
require 'rspec/core/sandbox'
require_relative 'support/generator_helper'

RSpec.describe 'ruby2html:component' do
  include GeneratorHelper
  include Ruby2html::TestHelpers

  after { %i[CardComponent Admin CardComponentTest].each { |name| Object.send(:remove_const, name) if Object.const_defined?(name, false) } }

  it 'writes a component with a keyword argument per field, and its spec' do
    generate('ruby2html:component', 'Card', 'title', 'body:text')
    expect(generated_files).to eq(%w[app/components/card_component.rb spec/components/card_component_spec.rb])
    expect(read('app/components/card_component.rb')).to eq(<<~RUBY)
      class CardComponent < Ruby2html::Component
        def initialize(title:, body:)
          @title = title
          @body = body
        end

        def view_template
          div class: "card" do
            p @title
            p @body
            content
          end
        end
      end
    RUBY
    expect(read('spec/components/card_component_spec.rb')).to eq(<<~RUBY)
      require "rails_helper"

      RSpec.describe CardComponent do
        include Ruby2html::TestHelpers

        it "renders its attributes and content" do
          html = render_component(CardComponent.new(title: "MyString", body: "MyText")) { em "content" }

          expect(html).to include("MyString", "MyText", "<em>content</em>")
        end
      end
    RUBY
  end

  it 'renders' do
    generate('ruby2html:component', 'CardComponent', 'title', 'body:text')
    load path('app/components/card_component.rb')
    expect(render_component(CardComponent.new(title: '<T>', body: 'B')) { em 'x' })
      .to eq('<div class="card"><p>&lt;T&gt;</p><p>B</p><em>x</em></div>')
  end

  it 'handles a namespace and no fields' do
    generate('ruby2html:component', 'Admin::UserCard')
    expect(read('spec/components/admin/user_card_component_spec.rb'))
      .to include('RSpec.describe Admin::UserCardComponent do', 'render_component(Admin::UserCardComponent.new) { em "content" }')
    Object.const_set(:Admin, Module.new) # Zeitwerk defines it from the directory
    load path('app/components/admin/user_card_component.rb')
    expect(render_component(Admin::UserCardComponent.new)).to eq('<div class="user-card"></div>')
  end

  it 'writes a passing spec and a passing Minitest test, whatever the field types' do
    fields = %w[title count:integer active:boolean on:date owner:references tags:array]
    generate('ruby2html:component', 'Card', *fields)
    generate('ruby2html:component', 'Card', *fields, '--test-framework=test_unit', '--force')
    load path('app/components/card_component.rb')

    write('test/test_helper.rb', '')
    $LOAD_PATH.unshift(path('test'))
    load path('test/components/card_component_test.rb')
    test_name = CardComponentTest.public_instance_methods.grep(/\Atest_/).fetch(0)
    expect(Minitest::Test.instance_method(:run).bind_call(CardComponentTest.new(test_name)).failures).to eq([])

    RSpec::Core::Sandbox.sandboxed do
      load path('spec/components/card_component_spec.rb')
      expect(RSpec.world.example_groups.map { |group| group.run(RSpec::Core::NullReporter) }).to eq([true])
    end
  ensure
    $LOAD_PATH.delete(path('test'))
    Minitest::Runnable.runnables.delete(CardComponentTest)
  end

  it 'follows --no-test-framework and rails destroy' do
    generate('ruby2html:component', 'Card', '--no-test-framework')
    expect(generated_files).to eq(['app/components/card_component.rb'])
    generate('ruby2html:component', 'Card', '--no-test-framework', behavior: :revoke)
    expect(generated_files).to eq([])
  end

  describe 'the parent class' do
    def parent_after(application_component, *options)
      write('app/components/application_component.rb', application_component)
      generate('ruby2html:component', 'Card', '--force', *options)
      read('app/components/card_component.rb')[/class CardComponent < (.+)/, 1]
    end

    it 'is ApplicationComponent when that is a Ruby2html::Component, not when it is a ViewComponent' do
      expect(parent_after("class ApplicationComponent < Ruby2html::Component\nend\n")).to eq('ApplicationComponent')
      expect(parent_after("class ApplicationComponent < ViewComponent::Base\nend\n")).to eq('Ruby2html::Component')
      expect(parent_after("class ApplicationComponent < ViewComponent::Base\nend\n", '--parent=BaseCard')).to eq('BaseCard')
    end

    it 'is never the component itself' do
      write('app/components/application_component.rb', "class ApplicationComponent < Ruby2html::Component\nend\n")
      generate('ruby2html:component', 'Application', '--force')
      expect(read('app/components/application_component.rb'))
        .to start_with("class ApplicationComponent < Ruby2html::Component\n").and include('def view_template') # not the file from above
    end
  end

  it 'rejects a field that no keyword argument can carry, and accepts the names Active Record reserves' do
    ['class', 'user-name', '1st', "x = system('id')", ''].each do |name|
      expect(generate('ruby2html:component', 'Card', name)).to include("'#{name}' can't be a component attribute")
      expect(generated_files).to eq([])
    end
    generate('ruby2html:component', 'Card', 'errors', 'attributes')
    expect(read('app/components/card_component.rb')).to include('def initialize(errors:, attributes:)')
  end

  it "rejects a field that would overwrite the renderer's state" do
    state = nil
    probe = Class.new(Ruby2html::Component) { define_method(:view_template) { div { state = instance_variables } } }
    render_component(probe.new) { em 'x' }
    expect(state).to include(:@current_output)

    state.each do |variable|
      name = variable.to_s.delete_prefix('@')
      expect(generate('ruby2html:component', 'Card', name)).to include("'#{name}' can't be a component attribute")
      expect(generated_files).to eq([])
    end
  end

  it 'rejects a field given twice' do
    expect(generate('ruby2html:component', 'Card', 'title', 'body', 'title:text')).to include("'title' can't be a component attribute")
    expect(generated_files).to eq([])
  end

  it 'takes fields named like tags, helpers and methods of a component' do
    fields = %w[content helpers render capture output title class_name object_id]
    generate('ruby2html:component', 'Card', *fields)
    load path('app/components/card_component.rb')
    expect(render_component(CardComponent.new(**fields.index_by(&:to_sym))) { em 'x' })
      .to eq(%(<div class="card">#{fields.map { |name| "<p>#{name}</p>" }.join}<em>x</em></div>))
  end

  it 'refuses to take the name of an existing class' do
    expect(generate('ruby2html:component', 'First')).to include("The name 'FirstComponent' is either already used")
    expect(generated_files).to eq([])
  end
end
