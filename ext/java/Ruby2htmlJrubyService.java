// JRuby's only native code: a byte-level HTML escaper, the renderer's hottest
// primitive. Everything else (tag methods, attributes, content rules) stays in
// the pure-Ruby twin (lib/gem/ruby2html/render/pure_ruby.rb), which JRuby's JIT
// optimizes well; on TruffleRuby even the C extension loses to pure Ruby, so
// only JRuby gets this. The C extension (ext/ruby2html/html_escape.c) is the
// reference; this must stay byte-identical with it and with PureRuby.escape.
//
// require 'ruby2html/ruby2html_jruby' loads this: JRuby maps the base name
// ruby2html_jruby to the class Ruby2htmlJrubyService (CamelCase + "Service") in
// the default package, so the name and package here are load-bearing.
//
// Built by rake-compiler's Rake::JavaExtensionTask (see Rakefile) into
// lib/gem/ruby2html/ruby2html_jruby.jar and shipped in the -java platform gem.

import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import org.jruby.Ruby;
import org.jruby.RubyModule;
import org.jruby.RubyString;
import org.jruby.anno.JRubyMethod;
import org.jruby.runtime.ThreadContext;
import org.jruby.runtime.builtin.IRubyObject;
import org.jruby.runtime.load.BasicLibraryService;
import org.jruby.util.ByteList;

public class Ruby2htmlJrubyService implements BasicLibraryService {
    // getOrCreateModule/defineModuleUnder/defineAnnotatedMethods are marked
    // deprecated on JRuby 10 but remain the load-service API and still work; the
    // context-taking replacements are not available on the JRuby versions in CI.
    @SuppressWarnings("deprecation")
    public boolean basicLoad(final Ruby runtime) {
        final RubyModule javaNative =
            runtime.getOrCreateModule("Ruby2html").defineModuleUnder("JavaNative");
        javaNative.defineAnnotatedMethods(Escaper.class);
        return true;
    }

    public static final class Escaper {
        // By byte value: what it becomes (null = not escapable), and how much longer that is.
        private static final byte[][] ENTITIES = new byte[256][];
        private static final byte[] EXTRA = new byte[256];

        static {
            entity('&', "&amp;");
            entity('<', "&lt;");
            entity('>', "&gt;");
            entity('"', "&quot;");
            entity('\'', "&#39;");
        }

        private static void entity(final char c, final String text) {
            ENTITIES[c] = text.getBytes(StandardCharsets.US_ASCII);
            EXTRA[c] = (byte) (text.length() - 1);
        }

        // Ruby2html::JavaNative.escape(str) -> String
        //
        // str has already been run through PureRuby.utf8_compatible, so its
        // encoding is UTF-8, US-ASCII or BINARY. All five escapable characters
        // are ASCII, so escaping byte by byte is identical across those
        // encodings and for bytes that are invalid UTF-8 (the C extension and
        // PureRuby both pass such bytes through). The result keeps the input's
        // encoding. A clean string is returned unchanged (same object), which
        // PureRuby.escape_html relies on to avoid a copy.
        @JRubyMethod(name = "escape", module = true)
        public static IRubyObject escape(final ThreadContext ctx, final IRubyObject self,
                                         final IRubyObject arg) {
            final RubyString str = (RubyString) arg;
            final ByteList in = str.getByteList();
            final int begin = in.getBegin(), end = begin + in.getRealSize();

            if (isClean(in.getUnsafeBytes(), begin, end)) return str; // hand back the same string

            // From here on a copy: every byte is read twice, and another thread may
            // be changing the string in between.
            final byte[] src = Arrays.copyOfRange(in.getUnsafeBytes(), begin, end);
            long size = src.length;
            for (final byte b : src) size += EXTRA[b & 0xFF];
            if (size > Integer.MAX_VALUE) throw ctx.runtime.newArgumentError("string too large to escape");

            final byte[] out = new byte[(int) size];
            int copied = 0, to = 0;
            for (int at = 0; at < src.length; at++) {
                final byte[] entity = ENTITIES[src[at] & 0xFF];
                if (entity == null) continue;
                System.arraycopy(src, copied, out, to, at - copied);
                to += at - copied;
                System.arraycopy(entity, 0, out, to, entity.length);
                to += entity.length;
                copied = at + 1;
            }
            System.arraycopy(src, copied, out, to, src.length - copied);
            // ASCII was replaced with ASCII, so what JRuby knows of the input's characters
            // (all ASCII, valid, broken or not looked at yet) holds for the result too: the
            // append to the buffer that follows need not scan it again.
            return RubyString.newString(ctx.runtime, new ByteList(out, in.getEncoding(), false), str.getCodeRange());
        }

        private static boolean isClean(final byte[] src, final int begin, final int end) {
            for (int i = begin; i < end; i++) {
                if (EXTRA[src[i] & 0xFF] != 0) return false;
            }
            return true;
        }
    }
}
