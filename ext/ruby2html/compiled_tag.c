/*
 * Entry points of compiled .html.rb templates. TemplateCompiler renders the
 * literal parts of a tag call once, at compile time; what a render still has
 * to do is:
 *
 *   __r2h_html(html)
 *       append markup known at compile time
 *   __r2h_tag(close, content, fragment, key, value, ..., fragment) { ... }
 *       a tag with something dynamic: attribute values, content or a block
 *
 * Fragments are literal markup, written between the dynamic values:
 *
 *   a 'Home', href: url, class: 'nav'
 *   __r2h_tag(nil, nil, '<a href="', :href, url, '" class="nav">Home</a>')
 *
 * The one before a key ends in ` key="` and the one after its value starts
 * with the closing quote, so a String or a small Integer, the common cases,
 * goes straight between them. Any other value takes back ` key="` and that
 * quote and is written by the rules in attributes.c.
 *
 * No Hash is allocated, and the call evaluates the values before anything is
 * written, in source order, as the call it replaces did.
 */
#include "buffer.h"

static int utf8_index, usascii_index;

typedef struct {
    VALUE buf;
    const VALUE *parts; /* fragment, key, value, fragment, key, value, ... */
    int count;
    long skip; /* 1: the closing quote the next fragment starts with isn't wanted */
} start_tag;

static VALUE append_dynamic_attributes(VALUE data)
{
    start_tag *tag = (start_tag *)data;
    VALUE buf = tag->buf;

    for (int i = 0; i < tag->count; i += 3) {
        VALUE fragment = tag->parts[i], key = tag->parts[i + 1], value = tag->parts[i + 2];
        const char *p = RSTRING_PTR(fragment) + tag->skip;
        const long len = RSTRING_LEN(fragment) - tag->skip;

        /* buf as its own attribute: what it holds depends on the exact order of the writes. */
        if (RB_TYPE_P(value, T_STRING) && value != buf) {
            r2h_append_escaped_wrapped(buf, p, len, value, NULL, 0);
            tag->skip = 0;
        } else if (FIXNUM_P(value)) {
            r2h_buf_cat(buf, p, len);
            r2h_append_long(buf, FIX2LONG(value));
            tag->skip = 0;
        } else {
            r2h_buf_cat(buf, p, len - (RSTRING_LEN(rb_sym2str(key)) + 3));
            r2h_append_attribute(buf, key, value);
            tag->skip = 1;
        }
        RB_GC_GUARD(fragment);
    }
    return Qnil;
}

/* Rolls a half-written start tag back when a value raises or throws: see open_tag in tag_render.c. */
static void append_start_tag(start_tag *tag)
{
    const long mark = RSTRING_LEN(tag->buf);
    int state = 0;

    rb_protect(append_dynamic_attributes, (VALUE)tag, &state);
    if (state) {
        if (!OBJ_FROZEN(tag->buf) && RSTRING_LEN(tag->buf) >= mark) rb_str_resize(tag->buf, mark);
        rb_jump_tag(state);
    }
}

/*
 * Can `span text, class: 'x'` be written with one buffer append? Transcoding
 * the text can raise, which must leave the start tag behind, and buf's own
 * bytes include it.
 */
static int is_plain_text(VALUE content, VALUE buf)
{
    if (!RB_TYPE_P(content, T_STRING) || RBASIC_CLASS(content) != rb_cString || content == buf) return 0;

    const int index = ENCODING_GET_INLINED(content);
    return index == utf8_index || index == usascii_index;
}

/*
 * Frozen, as the literals of a compiled template are: writing to the buffer
 * and a value's to_s would otherwise change markup that is still to be read.
 */
static void check_markup(VALUE markup)
{
    Check_Type(markup, T_STRING);
    if (!OBJ_FROZEN(markup)) rb_raise(rb_eArgError, "ruby2html: the markup of a compiled tag must be frozen");
}

/* Only TemplateCompiler writes these calls; a hand-written one must not crash the process. */
static void check_parts(int argc, const VALUE *argv)
{
    if (argc < 3 || argc % 3) rb_raise(rb_eArgError, "ruby2html: malformed compiled tag");
    if (!NIL_P(argv[0])) check_markup(argv[0]);
    check_markup(argv[2]);
    for (int i = 3; i < argc; i += 3) {
        Check_Type(argv[i], T_SYMBOL);
        check_markup(argv[i + 2]);
        if (RSTRING_LEN(argv[i - 1]) < RSTRING_LEN(rb_sym2str(argv[i])) + 4 || RSTRING_LEN(argv[i + 2]) == 0) {
            rb_raise(rb_eArgError, "ruby2html: malformed compiled tag");
        }
    }
}

static VALUE native_compiled_tag(int argc, VALUE *argv, VALUE self)
{
    check_parts(argc, argv);

    VALUE close = argv[0], content = argv[1], last = argv[argc - 1];
    VALUE buf = r2h_current_buffer(self);
    start_tag tag = { buf, argv + 2, argc - 3, 0 };

    if (tag.count) append_start_tag(&tag);

    const char *p = RSTRING_PTR(last) + tag.skip;
    const long len = RSTRING_LEN(last) - tag.skip;

    if (rb_block_given_p()) {
        r2h_buf_cat(buf, p, len);
        const long before = RSTRING_LEN(buf);
        VALUE result = rb_yield_values2(0, NULL);
        if (RSTRING_LEN(buf) == before) r2h_append_block_result(buf, result);
    } else if (!NIL_P(close) && is_plain_text(content, buf)) {
        r2h_append_escaped_wrapped(buf, p, len, content, RSTRING_PTR(close), RSTRING_LEN(close));
        close = Qnil;
    } else {
        r2h_buf_cat(buf, p, len);
        r2h_append_text(buf, content);
    }
    if (!NIL_P(close)) r2h_buf_cat(buf, RSTRING_PTR(close), RSTRING_LEN(close));
    RB_GC_GUARD(close);
    RB_GC_GUARD(last);
    RB_GC_GUARD(buf);
    return Qnil;
}

static VALUE native_compiled_html(VALUE self, VALUE html)
{
    Check_Type(html, T_STRING);
    r2h_append_raw(r2h_current_buffer(self), html);
    return Qnil;
}

void r2h_init_compiled_tag(VALUE native)
{
    utf8_index = rb_utf8_encindex();
    usascii_index = rb_usascii_encindex();

    rb_define_method(native, "__r2h_html", native_compiled_html, 1);
    rb_define_method(native, "__r2h_tag", native_compiled_tag, -1);
}
