# frozen_string_literal: true

module Ruby2html
  # Entry points of compiled .html.rb templates (see TemplateCompiler), the
  # twins of ext/ruby2html/compiled_tag.c, where the protocol is documented.
  module PureRuby
    def __r2h_html(html)
      buffer = @current_output
      buffer = __r2h_output(buffer) unless buffer && buffer.equal?(@__r2h_output)
      buffer << html
      nil
    end

    # parts: key, value, fragment, key, value, fragment, ...
    def __r2h_tag(close, content, fragment, *parts)
      __r2h_unfrozen_markup unless close.frozen? && fragment.frozen?
      buffer = @current_output
      buffer = __r2h_output(buffer) unless buffer && buffer.equal?(@__r2h_output)
      if parts.empty?
        buffer << fragment
      else
        __r2h_start_tag(buffer, fragment, parts)
      end

      if block_given?
        size = buffer.bytesize
        result = yield
        __r2h_block_result(buffer, result) if buffer.bytesize == size
      else
        __r2h_text(buffer, content)
      end
      buffer << close if close
      nil
    end

    private
      # See check_markup in compiled_tag.c.
      def __r2h_unfrozen_markup
        raise ArgumentError, 'ruby2html: the markup of a compiled tag must be frozen'
      end

      # Rolls back like __r2h_open_tag when a value's #to_s raises or throws.
      # A while loop: it runs for every dynamic tag, without a block to call.
      def __r2h_start_tag(buffer, fragment, parts)
        mark = buffer.bytesize
        index = 0
        while index < parts.size
          key = parts[index]
          value = parts[index + 1]
          following = parts[index + 2]
          __r2h_unfrozen_markup unless following.frozen?
          if String === value || Integer === value
            buffer << fragment << PureRuby.escape(PureRuby.as_string(value))
          else
            buffer << fragment.byteslice(0, fragment.bytesize - key.name.bytesize - 3) # without ` key="`
            __r2h_attributes(buffer, { key => value }, nil) unless value.equal?(nil)
            following = following.byteslice(1..) # nor the closing quote
          end
          fragment = following
          index += 3
        end
        buffer << fragment
        written = true
      ensure
        buffer.replace(buffer.byteslice(0, mark)) if !written && !buffer.frozen? && buffer.bytesize >= mark
      end
  end
end
