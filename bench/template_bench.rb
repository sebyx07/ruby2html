# frozen_string_literal: true

# One page as Rails compiles it: from a .html.rb template, from the same
# template without the folding of literal markup (TemplateCompiler's
# optimize: false), and from ERB (Erubi, through ActionView's own handler).
#
#   bundle exec ruby --disable-yjit bench/template_bench.rb
#   bundle exec ruby --yjit bench/template_bench.rb
#   RUBY2HTML_DISABLE_EXT=1 bundle exec ruby bench/template_bench.rb   # pure-Ruby fallback
#   BENCH_TIME=5 ...                                                   # seconds per ips run

$LOAD_PATH.unshift(File.expand_path('../lib', __dir__))
require 'action_view'
require_relative '../lib/gem/ruby2html'
require 'benchmark/ips'

module TemplateBench
  PRODUCTS = Array.new(100) do |i|
    { id: i, url: "/products/#{i}?ref=list&page=#{i / 10}", name: "Product #{i} <limited> & \"special\"",
      text: "Description for product #{i}. It's great: 5 > 4 & 3 < 4.", price: "$#{i * 3}.99", stock: i % 7, sale: (i % 5).zero? }
  end.freeze
  LINKS = Array.new(5) { |i| { url: "/section/#{i}", label: "Section #{i}", current: i == 2 } }.freeze

  RUBY = <<~'RUBY'
    header class: 'site-header' do
      a 'Store & Co.', href: '/', class: 'brand', 'aria-label': 'Home'
      nav class: 'nav', 'aria-label': 'Main' do
        ul class: 'nav-list' do
          @links.each do |link|
            li class: 'nav-item' do
              a link[:label], href: link[:url], class: 'nav-link', 'aria-current': (link[:current] ? 'page' : nil)
            end
          end
        end
      end
    end
    main id: 'content', class: 'container' do
      h1 'Products', class: 'title'
      form action: '/products', method: 'get', class: 'search' do
        label 'Search', for: 'q'
        input type: 'search', id: 'q', name: 'q', value: @query, placeholder: 'Name'
        button 'Go', type: 'submit', class: 'btn btn-primary'
      end
      table class: 'table table-striped' do
        thead do
          tr do
            th 'Product', scope: 'col'
            th 'Description', scope: 'col'
            th 'Price', scope: 'col'
            th 'Stock', scope: 'col'
          end
        end
        tbody do
          @products.each do |product|
            tr id: "product-#{product[:id]}", class: 'product' do
              td class: 'name' do
                a product[:name], href: product[:url], title: product[:name], class: 'link'
                span 'Sale', class: 'badge badge-sale' if product[:sale]
              end
              td product[:text], class: 'text'
              td product[:price], class: 'price'
              td product[:stock], data: { stock: true }
            end
          end
        end
      end
    end
    footer class: 'site-footer' do
      p '© 2026 Store & Co.', class: 'legal'
      a 'Privacy', href: '/privacy', class: 'footer-link'
    end
  RUBY

  ERB = <<~'ERB'.gsub(/\n\s*/, '')
    <header class="site-header"><a href="/" class="brand" aria-label="Home">Store &amp; Co.</a>
    <nav class="nav" aria-label="Main"><ul class="nav-list"><% @links.each do |link| %>
    <li class="nav-item"><a href="<%= link[:url] %>" class="nav-link"<% if link[:current] %> aria-current="page"<% end %>><%= link[:label] %></a></li>
    <% end %></ul></nav></header>
    <main id="content" class="container"><h1 class="title">Products</h1>
    <form action="/products" method="get" class="search"><label for="q">Search</label>
    <input type="search" id="q" name="q" value="<%= @query %>" placeholder="Name" />
    <button type="submit" class="btn btn-primary">Go</button></form>
    <table class="table table-striped"><thead><tr><th scope="col">Product</th><th scope="col">Description</th>
    <th scope="col">Price</th><th scope="col">Stock</th></tr></thead>
    <tbody><% @products.each do |product| %>
    <tr id="product-<%= product[:id] %>" class="product"><td class="name">
    <a href="<%= product[:url] %>" title="<%= product[:name] %>" class="link"><%= product[:name] %></a>
    <% if product[:sale] %><span class="badge badge-sale">Sale</span><% end %></td>
    <td class="text"><%= product[:text] %></td><td class="price"><%= product[:price] %></td>
    <td data-stock="true"><%= product[:stock] %></td></tr><% end %></tbody></table></main>
    <footer class="site-footer"><p class="legal">© 2026 Store &amp; Co.</p><a href="/privacy" class="footer-link">Privacy</a></footer>
  ERB

  VIEW = ActionView::Base.with_empty_template_cache.with_view_paths([], products: PRODUCTS, links: LINKS, query: 'a "b"')

  def self.template(source, handler, extension)
    ActionView::Template.new(source, "page.html.#{extension}", handler, locals: [], format: :html, virtual_path: "page_#{extension}")
  end

  ENGINES = {
    'html.rb' => template(RUBY, Ruby2html::TemplateHandler, 'rb'),
    'erubi' => template(ERB, ActionView::Template::Handlers::ERB, 'erb')
  }

  # Not in a version older than the folding, which bin/bench-compare may run.
  if Ruby2html::RailsComponents::TemplateCompiler.method(:compile).parameters.include?([:key, :optimize])
    class UnfoldedHandler < Ruby2html::TemplateHandler
      def self.call(template, source)
        compiled_code(template, Ruby2html::RailsComponents::TemplateCompiler.compile(source, optimize: false))
      end
    end
    ENGINES['html.rb, not folded'] = template(RUBY, UnfoldedHandler, 'rb0')
  end

  def self.render(template) = template.render(VIEW, {})

  def self.allocations(template, iterations = 200)
    GC.start
    GC.disable
    before = GC.stat(:total_allocated_objects)
    iterations.times { render(template) }
    (GC.stat(:total_allocated_objects) - before) / iterations.to_f
  ensure
    GC.enable
  end
end

pages = TemplateBench::ENGINES.transform_values { |template| TemplateBench.render(template) }
abort 'The engines render different pages' unless pages.values.uniq.size == 1

yjit = defined?(RubyVM::YJIT) ? RubyVM::YJIT.enabled? : 'unavailable'
puts "Ruby #{RUBY_VERSION} yjit=#{yjit} ruby2html=#{Ruby2html::IMPLEMENTATION}"
puts "page size: #{pages.values.first.bytesize} bytes"

puts "\nallocated objects per render:"
TemplateBench::ENGINES.each { |name, template| puts format('  %-20s %8.1f', name, TemplateBench.allocations(template)) }

Benchmark.ips do |x|
  x.config(time: Float(ENV.fetch('BENCH_TIME', 2)), warmup: 0.5)
  TemplateBench::ENGINES.each { |name, template| x.report(name) { TemplateBench.render(template) } }
  x.compare!
end
