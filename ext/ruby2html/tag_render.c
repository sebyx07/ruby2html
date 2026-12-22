/*
 * Tag methods (div, p, img, ...) implemented in C.
 *
 * Each tag is a C method, so a call costs no Ruby frame, no *args or **kwargs
 * allocation when called without keywords, and block content is rendered
 * straight into the shared buffer (open tag, yield, close tag) instead of
 * into a nested buffer that is copied afterwards.
 *
 * The tag list itself lives in Ruby (Render::HTML5_TAGS). A C method can't
 * carry data, so define_tag binds each tag to a slot of a fixed pool of
 * one-line trampolines, each of which passes its slot to render_tag.
 * custom_element renders any other element: same render_tag, with a tag
 * built on the C stack.
 */
#include "buffer.h"

#define R2H_MAX_TAGS 200
#define R2H_MAX_TAG_NAME 64

typedef struct {
    long open_len;
    long name_len; /* "<div" is open[0, name_len + 1) */
    long close_len;
    int is_void;
    char open[R2H_MAX_TAG_NAME + 4];  /* "<div>", or "<br />" for void tags */
    char close[R2H_MAX_TAG_NAME + 3]; /* "</div>" */
} r2h_tag;

static r2h_tag tags[R2H_MAX_TAGS];
static ID tag_methods[R2H_MAX_TAGS];
/* Name length of the void tags, 0 for the others (see is_void_name). */
static unsigned char void_name_len[R2H_MAX_TAGS];
static int tag_count;

typedef struct {
    VALUE buf;
    VALUE attrs;
} attrs_args;

static VALUE append_attributes_protected(VALUE data)
{
    const attrs_args *args = (const attrs_args *)data;
    r2h_append_attributes(args->buf, args->attrs);
    return Qnil;
}

static void open_tag(VALUE buf, const r2h_tag *tag, VALUE attrs)
{
    if (NIL_P(attrs)) {
        r2h_buf_cat(buf, tag->open, tag->open_len);
        return;
    }
    /*
     * If an attribute raises (invalid name, a value's to_s raising) and the
     * caller rescues, a half-written `<div class="x` would turn whatever is
     * appended next into markup. Roll the buffer back to before the tag.
     */
    const long mark = RSTRING_LEN(buf);
    r2h_buf_cat(buf, tag->open, tag->name_len + 1);
    attrs_args args = { buf, attrs };
    int state = 0;
    rb_protect(append_attributes_protected, (VALUE)&args, &state);
    if (state) {
        /*
         * rb_str_resize (not set_len): the failing to_s may have replaced,
         * shared or shrunk the buffer. Leave a frozen buffer alone so the
         * original exception propagates.
         */
        if (!OBJ_FROZEN(buf) && RSTRING_LEN(buf) >= mark) rb_str_resize(buf, mark);
        rb_jump_tag(state);
    }
    if (tag->is_void) {
        R2H_BUF_CAT_LIT(buf, " />");
    } else {
        R2H_BUF_CAT_LIT(buf, ">");
    }
}

/*
 * tag(content = nil, **attributes) { ... }
 *
 * With a block, the block's output is the content (content is ignored);
 * void tags ignore content and block.
 */
static VALUE render_tag(int argc, VALUE *argv, VALUE self, const r2h_tag *tag)
{
    VALUE attrs = Qnil, content = Qnil;

    if (argc > 0 && rb_keyword_given_p()) {
        attrs = argv[--argc];
        if (RHASH_EMPTY_P(attrs)) attrs = Qnil;
    }
    if (argc > 1) rb_error_arity(argc, 0, 1);
    if (argc == 1) content = argv[0];

    VALUE buf = r2h_current_buffer(self);
    const int block_given = rb_block_given_p();

    /* Fast path for the most common shape, `li "text"`: one buffer write. */
    if (NIL_P(attrs) && !block_given && !tag->is_void && RB_TYPE_P(content, T_STRING) &&
        RBASIC_CLASS(content) == rb_cString) {
        r2h_append_escaped_wrapped(buf, tag->open, tag->open_len, content, tag->close, tag->close_len);
        return Qnil;
    }

    open_tag(buf, tag, attrs);
    if (tag->is_void) return Qnil;

    if (block_given) {
        const long before = RSTRING_LEN(buf);
        VALUE result = rb_yield_values2(0, NULL);
        if (RSTRING_LEN(buf) == before) r2h_append_block_result(buf, result);
    } else {
        r2h_append_text(buf, content);
    }
    r2h_buf_cat(buf, tag->close, tag->close_len);
    RB_GC_GUARD(buf);
    return Qnil;
}

#define R2H_TRAMPOLINE(n) \
    static VALUE tag_##n(int argc, VALUE *argv, VALUE self) { return render_tag(argc, argv, self, &tags[n]); }
#define R2H_TRAMPOLINE_REF(n) tag_##n,
#define R2H_TEN(M, d) M(d##0) M(d##1) M(d##2) M(d##3) M(d##4) M(d##5) M(d##6) M(d##7) M(d##8) M(d##9)
#define R2H_TWO_HUNDRED(M) \
    R2H_TEN(M, ) R2H_TEN(M, 1) R2H_TEN(M, 2) R2H_TEN(M, 3) R2H_TEN(M, 4) R2H_TEN(M, 5) R2H_TEN(M, 6) \
    R2H_TEN(M, 7) R2H_TEN(M, 8) R2H_TEN(M, 9) R2H_TEN(M, 10) R2H_TEN(M, 11) R2H_TEN(M, 12) R2H_TEN(M, 13) \
    R2H_TEN(M, 14) R2H_TEN(M, 15) R2H_TEN(M, 16) R2H_TEN(M, 17) R2H_TEN(M, 18) R2H_TEN(M, 19)

R2H_TWO_HUNDRED(R2H_TRAMPOLINE)

typedef VALUE (*r2h_tag_fn)(int, VALUE *, VALUE);
static const r2h_tag_fn trampolines[R2H_MAX_TAGS] = { R2H_TWO_HUNDRED(R2H_TRAMPOLINE_REF) };

/*
 * Tag names are written unescaped, so a name is an ASCII letter followed by
 * ASCII letters, digits and dashes. Letters keep their case (SVG's
 * linearGradient). `name` must be UTF-8 compatible.
 */
static void validate_tag_name(VALUE name)
{
    const char *p = RSTRING_PTR(name);
    const long len = RSTRING_LEN(name);
    int valid = len > 0 && len <= R2H_MAX_TAG_NAME && ISALPHA(p[0]);

    for (long i = 1; valid && i < len; i++) valid = ISALNUM(p[i]) || p[i] == '-';
    if (valid) return;

    /* Labelled UTF-8 like the output, whatever the name's encoding was. */
    VALUE shown = rb_utf8_str_new(p, len);
    RB_GC_GUARD(name);
    rb_raise(rb_eArgError, "invalid tag name: %+" PRIsVALUE, shown);
}

static void fill_tag(r2h_tag *tag, VALUE name, int is_void)
{
    const char *p = RSTRING_PTR(name);
    const long len = RSTRING_LEN(name);
    const char *const end = is_void ? " />" : ">";
    const long end_len = is_void ? 3 : 1;

    tag->is_void = is_void;
    tag->name_len = len;
    tag->open_len = 1 + len + end_len;
    tag->close_len = len + 3;
    tag->open[0] = '<';
    memcpy(tag->open + 1, p, (size_t)len);
    memcpy(tag->open + 1 + len, end, (size_t)end_len);
    tag->close[0] = '<';
    tag->close[1] = '/';
    memcpy(tag->close + 2, p, (size_t)len);
    tag->close[2 + len] = '>';
    RB_GC_GUARD(name);
}

static int slot_for(ID method)
{
    for (int i = 0; i < tag_count; i++) {
        if (tag_methods[i] == method) return i;
    }
    if (tag_count == R2H_MAX_TAGS) rb_raise(rb_eRuntimeError, "ruby2html: more than %d tags", R2H_MAX_TAGS);
    return tag_count++;
}

/* Ruby2html::Native.define_tag(method_name, tag_name, void) */
static VALUE native_define_tag(VALUE native, VALUE method_name, VALUE tag_name, VALUE is_void)
{
    const ID method = rb_to_id(method_name);
    StringValue(tag_name);
    validate_tag_name(tag_name);

    const int slot = slot_for(method);
    fill_tag(&tags[slot], tag_name, RTEST(is_void) ? 1 : 0);
    tag_methods[slot] = method;
    void_name_len[slot] = RTEST(is_void) ? (unsigned char)RSTRING_LEN(tag_name) : 0;

    /* rb_define_method (not _id): TruffleRuby doesn't implement rb_define_method_id. */
    rb_define_method(native, rb_id2name(method), trampolines[slot], -1);
    return Qnil;
}

/* Is this a void tag of the table? HTML reads tag names in any case. */
static int is_void_name(VALUE name)
{
    const long len = RSTRING_LEN(name);
    const unsigned char *const end = void_name_len + tag_count;
    const unsigned char *p = void_name_len;

    while ((p = memchr(p, (int)len, (size_t)(end - p)))) {
        if (STRNCASECMP(tags[p - void_name_len].open + 1, RSTRING_PTR(name), (size_t)len) == 0) return 1;
        p++;
    }
    return 0;
}

/* custom_element(name, content = nil, **attributes) { ... }: a tag by name. */
static VALUE native_custom_element(int argc, VALUE *argv, VALUE self)
{
    const int positional = rb_keyword_given_p() ? argc - 1 : argc;
    if (positional < 1 || positional > 2) rb_error_arity(positional, 1, 2);

    /* The name is copied, so a block that changes the caller's String can't change the close tag. */
    VALUE name = r2h_utf8_compatible(r2h_name_to_str(argv[0]));
    r2h_tag tag;
    validate_tag_name(name);
    fill_tag(&tag, name, is_void_name(name));
    return render_tag(argc - 1, argv + 1, self, &tag);
}

void r2h_init_custom_element(VALUE native)
{
    rb_define_method(native, "custom_element", native_custom_element, -1);
}

void r2h_init_tags(VALUE native)
{
    rb_define_singleton_method(native, "define_tag", native_define_tag, 3);
}
