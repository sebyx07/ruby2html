# frozen_string_literal: true

require_relative 'render_spec_helper'
require 'open3'
require 'rbconfig'
require 'tmpdir'

begin
  require 'rbs'
  require 'rbs/cli'
  require 'rbs/test'
rescue LoadError
  nil
end

# sig/ is what editors and type checkers know of the gem, so it may not drift
# from the code: the tag signatures are generated, the others are compared with
# the real classes, and spec/sig/examples.rb calls both under RBS's type checks.
RSpec.describe 'RBS signatures' do
  root = File.expand_path('../..', __dir__)
  sig = File.join(root, 'sig')

  it 'has the generated tag signatures up to date' do
    output, status = Open3.capture2e(RbConfig.ruby, File.join(root, 'bin/generate-sig'), '--check')
    expect(status).to be_success, output
  end

  describe 'against the code', skip: ('the rbs gem is not in this bundle' unless defined?(RBS::CLI)) do
    # Constants of Ruby2html that are not API (Application is the demo app). A
    # new one belongs here or in sig/.
    internal = %i[Application Generators JavaNative Native PureRuby Railtie RailsComponents SourceLocations SvgTag TemplateHandler]
    # Modules that exist only in the signatures.
    signature_only = %w[::Ruby2html::DSL]

    builder =
      if defined?(RBS::CLI)
        loader = RBS::EnvironmentLoader.new
        loader.add(path: Pathname(sig))
        RBS::DefinitionBuilder.new(env: RBS::Environment.from_loader(loader).resolve_type_names)
      end
    declared = builder ? builder.env.class_decls.keys.select { |name| name.to_s.match?(/\A::Ruby2html(::|\z)/) } : []
    runtime_types = declared.reject { |name| signature_only.include?(name.to_s) }

    # The methods a definition declares in sig/, i.e. not those of Object or Module.
    define_method(:signed) do |definition|
      definition.methods.select { |_, method| method.defined_in.to_s.start_with?('::Ruby2html') }
    end

    def internal_name?(name)
      name.start_with?('__r2h')
    end

    # Other specs call Ruby2html.register_output_helper, which defines methods.
    def registered?(method)
      File.basename(method.source_location&.first.to_s) == 'output_helpers.rb'
    end

    # Native's tag methods are C functions without parameter names; its Ruby twin has them.
    def parameters(method)
      method = Ruby2html::PureRuby.instance_method(method.name) if method.owner.name == 'Ruby2html::Native'
      method.parameters
    end

    # What a call may pass, as [fewest, most positionals (nil: any), required keywords, all keywords (nil: any)].
    def shape_of_parameters(parameters)
      # `_name` is accepted and ignored: not worth a place in a signature.
      parameters = parameters.reject { |type, name| type == :opt && name.to_s.start_with?('_') }
      types = parameters.map(&:first)
      required = types.count(:req)
      [required, types.include?(:rest) ? nil : required + types.count(:opt),
       parameters.filter_map { |type, name| name if type == :keyreq }.sort,
       types.include?(:keyrest) ? nil : parameters.filter_map { |type, name| name if %i[key keyreq].include?(type) }.sort]
    end

    def shape_of_signature(method)
      functions = method.method_types.map(&:type)
      positionals = functions.map { |f| f.required_positionals.size + f.trailing_positionals.size }
      [positionals.min,
       functions.any?(&:rest_positionals) ? nil : functions.zip(positionals).map { |f, required| required + f.optional_positionals.size }.max,
       functions.map { |f| f.required_keywords.keys }.reduce(:&).sort,
       functions.any?(&:rest_keywords) ? nil : functions.flat_map { |f| f.required_keywords.keys + f.optional_keywords.keys }.uniq.sort]
    end

    # nil, or how the signature and the method disagree. Where the method takes
    # anything (`*args`, `...`) the signature may say more precisely what is meant.
    def disagreement(method, signature)
      code = shape_of_parameters(parameters(method))
      type = shape_of_signature(signature)
      positionals = type[0, 2] == code[0, 2] || (code[1].nil? && type[0] >= code[0])
      keywords = code[3].nil? ? (code[2] - type[2]).empty? : type[2, 2] == code[2, 2]
      block = signature.method_types.any?(&:block) || parameters(method).none? { |kind,| kind == :block }
      return if positionals && keywords && block

      "#{method.name}: the code takes #{parameters(method)}, sig/ says #{signature.method_types.join(' | ')}"
    end

    it 'validates' do
      log = StringIO.new
      logger, RBS.logger_output = RBS.logger_output, log
      status = RBS::CLI.new(stdout: log, stderr: log).run(['-I', sig, 'validate'])
      expect(status).to eq(0), log.string
    ensure
      RBS.logger_output = logger
    end

    it 'declares every public constant of Ruby2html, with its type' do
      constants = builder.env.constant_decls.select { |name, _| name.to_s.start_with?('::Ruby2html::') }
      names = (declared + constants.keys).map(&:to_s)
      expect(Ruby2html.constants.reject { |name| internal.include?(name) || names.include?("::Ruby2html::#{name}") }).to be_empty

      check = RBS::Test::TypeCheck.new(self_class: Object, builder:, sample_size: nil, unchecked_classes: [])
      constants.each do |name, constant|
        expect(check.value(Object.const_get(name.to_s), constant.decl.type)).to be(true), "#{name} is no #{constant.decl.type}"
      end
    end

    runtime_types.each do |type|
      describe type.to_s.delete_prefix('::') do
        let(:type_class) { Object.const_get(type.to_s) }
        let(:instance) { signed(builder.build_instance(type)) }
        let(:singleton) { signed(builder.build_singleton(type)).except(:new) }

        it 'is what the code defines, with the same superclass' do
          entry = builder.env.class_decls[type]
          expect(type_class.class).to eq(entry.is_a?(RBS::Environment::ClassEntry) ? Class : Module)
          ancestors = builder.ancestor_builder.instance_ancestors(type).ancestors.map { |ancestor| ancestor.name.to_s }
          expect(ancestors).to include("::#{type_class.superclass.name}") if type_class.is_a?(Class)
        end

        it 'has the public methods of the code' do
          methods = type_class.public_instance_methods.select do |name|
            method = type_class.instance_method(name)
            method.owner.name.to_s.start_with?('Ruby2html') && !internal_name?(name) && !registered?(method)
          end
          expect(instance.select { |_, method| method.public? }.keys).to match_array(methods)

          # Not API: hooks (def self.included), and what Struct gives its classes (C functions, no location).
          singleton_methods = type_class.singleton_methods(false).reject do |name|
            internal_name?(name) || name == :included || type_class.method(name).source_location.nil?
          end
          expect(singleton.keys).to match_array(singleton_methods)
        end

        it 'has private methods that exist' do
          missing = instance.reject { |name, method| method.public? || type_class.private_method_defined?(name) }.keys
          missing -= Ruby2html::Render::OUTPUT_HELPERS unless defined?(ActionView)
          expect(missing).to be_empty
        end

        it 'takes the same arguments' do
          disagreements = instance.filter_map do |name, signature|
            disagreement(type_class.instance_method(name), signature) if type_class.method_defined?(name) || type_class.private_method_defined?(name)
          end
          disagreements += singleton.filter_map { |name, signature| disagreement(type_class.method(name), signature) }
          expect(disagreements).to be_empty, disagreements.join("\n")
        end
      end
    end

    # The view has helpers named like tags, and the module included last hides them.
    it 'has a recipe in llms.txt that types the tags and the Rails helpers of the same name in templates' do
      recipe = File.read(File.join(root, 'llms.txt'))[/^```rbs\n(.*?)^```/m, 1]
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, 'rails.rbs'), "module ActionView\n  class Base\n  end\nend\n")
        File.write(File.join(dir, 'app.rbs'), recipe)
        loader = RBS::EnvironmentLoader.new
        [sig, dir].each { |path| loader.add(path: Pathname(path)) }
        env = RBS::Environment.from_loader(loader).resolve_type_names
        view = env.class_decls.keys.find { |name| name.to_s == '::ActionView::Base' }
        methods = RBS::DefinitionBuilder.new(env:).build_instance(view).methods

        expect(shape_of_signature(methods[:div])[0, 2]).to eq([0, 1])
        %i[label select textarea].each do |name|
          expect(methods[name].method_types.map { |type| type.type.required_positionals.size }).to eq([2, 0]), name.to_s
        end
      end
    end

    it 'describes what calls really pass and return' do
      env = { 'RBS_TEST_TARGET' => 'Ruby2html,Ruby2html::*', 'RBS_TEST_OPT' => "-I #{sig}", 'RBS_TEST_LOGLEVEL' => 'error' }
      command = [RbConfig.ruby, '-Ilib/gem', '-Ilib', '-rrbs/test/setup', 'spec/sig/examples.rb']
      output, status = Open3.capture2e(env, *command, chdir: root)
      expect(status).to be_success, output
    end
  end
end
