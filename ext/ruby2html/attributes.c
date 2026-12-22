/*
 * Attribute rendering, written straight into the output buffer.
 *
 *   nil                 -> omitted
 *   true / false        -> bare attribute / omitted; data-*, aria-* and the
 *                          enumerated draggable/spellcheck/contenteditable
 *                          get "true" / "false" because there the value matters
 *   class: Hash         -> tokens: each key whose value is truthy
 *   style: Hash         -> CSS declarations, nil/false values skipped:
 *                          { font_size: '12px' } -> font-size: 12px
 *   any other Hash      -> expanded: data: { user_id: 1 } -> data-user-id="1"
 *   Array               -> space-separated tokens, nil/false skipped; a Hash
 *                          in it adds the keys whose value is truthy
 *   anything else       -> to_s, escaped
 *
 * Only a top-level attribute named exactly `class` or `style` reads its Hash
 * this way: for every other name a Hash has always meant "expand".
 *
 * A Hash that selects nothing (class: { active: false }, style: {}, data: {})
 * writes no attribute; an Array always writes one (class: [] -> class="").
 *
 * Names are validated rather than escaped: a name containing quotes,
 * whitespace, = < > or / could inject markup, so it raises ArgumentError.
 * Nothing is cached: generating is cheaper than hashing the Hash for a cache
 * lookup, and a cache keyed by #hash can return another hash's attributes.
 */
#include "buffer.h"

/* Deeper nesting is a bug (or a self-referencing Hash/Array); refuse it
 * instead of recursing until the C stack overflows. */
#define R2H_MAX_NESTING 32

typedef struct {
    VALUE buf;
    VALUE prefix; /* name of the enclosing Hash attribute, or Qnil */
    int depth;
} attr_ctx;

static void check_nesting(int depth)
{
    if (depth > R2H_MAX_NESTING) rb_raise(rb_eArgError, "attributes nested more than %d levels deep", R2H_MAX_NESTING);
}

static int append_attribute(VALUE key, VALUE value, VALUE data);

static int is_invalid_name_byte(unsigned char c)
{
    return c <= ' ' || c == 0x7F || c == '"' || c == '\'' || c == '<' || c == '>' || c == '/' || c == '=';
}

/* An attribute, property or tag name as a String. */
VALUE r2h_name_to_str(VALUE name)
{
    if (SYMBOL_P(name)) return rb_sym2str(name);
    return rb_obj_as_string(name); /* a String as is */
}

/*
 * Error path only: report the full name as written (`data-x onclick`), like
 * PureRuby. Built from the raw bytes, labelled UTF-8 like the output: the
 * name may hold invalid bytes, which String#tr would raise on.
 */
NORETURN(static void raise_invalid_name(const attr_ctx *ctx, VALUE name));
static void raise_invalid_name(const attr_ctx *ctx, VALUE name)
{
    const int nested = !NIL_P(ctx->prefix);
    VALUE full = rb_utf8_str_new(NULL, 0);

    if (nested) {
        r2h_append_raw(full, ctx->prefix);
        R2H_BUF_CAT_LIT(full, "-");
    }
    const long offset = RSTRING_LEN(full);
    r2h_append_raw(full, name);
    if (nested) {
        char *p = RSTRING_PTR(full);
        for (long i = offset; i < RSTRING_LEN(full); i++) {
            if (p[i] == '_') p[i] = '-';
        }
    }
    rb_raise(rb_eArgError, "invalid attribute name: %+" PRIsVALUE, full);
}

/*
 * Writes ` name` (or ` prefix-name` with _ turned into -) and returns the
 * offset of the name within buf so callers can inspect or roll it back.
 */
static long append_name(const attr_ctx *ctx, VALUE key)
{
    VALUE name = r2h_utf8_compatible(r2h_name_to_str(key));
    if (name == ctx->buf) name = rb_str_dup(name); /* the writes below change buf */
    const long len = RSTRING_LEN(name);
    const int nested = !NIL_P(ctx->prefix);
    const long prefix_len = nested ? RSTRING_LEN(ctx->prefix) + 1 : 0;

    if (len == 0) rb_raise(rb_eArgError, "attribute name can't be empty");

    const long start = RSTRING_LEN(ctx->buf) + 1;
    char *out = r2h_buf_reserve(ctx->buf, 1 + prefix_len + len);
    const char *const src = RSTRING_PTR(name); /* read after the reserve: see grow in html_escape.c */
    *out++ = ' ';
    if (nested) {
        memcpy(out, RSTRING_PTR(ctx->prefix), (size_t)(prefix_len - 1));
        out += prefix_len - 1;
        *out++ = '-';
    }
    for (long i = 0; i < len; i++) {
        const unsigned char c = (unsigned char)src[i];
        if (is_invalid_name_byte(c)) {
            rb_str_set_len(ctx->buf, start - 1);
            raise_invalid_name(ctx, name);
        }
        *out++ = (nested && c == '_') ? '-' : (char)c;
    }
    r2h_buf_commit(ctx->buf, out);
    RB_GC_GUARD(name);
    return start;
}

static int has_prefix(const char *name, long len, const char *prefix, long prefix_len)
{
    return len >= prefix_len && memcmp(name, prefix, (size_t)prefix_len) == 0;
}

static int is_named(const char *name, long len, const char *word, long word_len)
{
    return len == word_len && memcmp(name, word, (size_t)word_len) == 0;
}

#define R2H_PREFIX(name, len, lit) has_prefix((name), (len), (lit), (long)(sizeof(lit) - 1))
#define R2H_NAMED(name, len, lit) is_named((name), (len), (lit), (long)(sizeof(lit) - 1))

/* Attributes whose true/false is a string value rather than presence. */
static int has_string_boolean(VALUE buf, long start)
{
    const char *name = RSTRING_PTR(buf) + start;
    const long len = RSTRING_LEN(buf) - start;

    return R2H_PREFIX(name, len, "data-") || R2H_PREFIX(name, len, "aria-") ||
        R2H_NAMED(name, len, "draggable") || R2H_NAMED(name, len, "spellcheck") ||
        R2H_NAMED(name, len, "contenteditable");
}

/* obj.to_s, escaped. html_safe? means nothing inside an attribute value. */
static void append_scalar(VALUE buf, VALUE obj)
{
    switch (rb_type(obj)) {
    case T_STRING:
        r2h_append_escaped(buf, obj);
        break;
    case T_SYMBOL:
        r2h_append_escaped(buf, rb_sym2str(obj));
        break;
    case T_FIXNUM:
        r2h_append_long(buf, FIX2LONG(obj));
        break;
    default:
        r2h_append_escaped(buf, rb_obj_as_string(obj));
    }
}

/* The items of one attribute value: tokens or CSS declarations. */
typedef struct {
    VALUE buf;
    int empty; /* no item written yet */
    int depth;
} value_list;

static void append_separator(value_list *list, const char *separator, long len)
{
    if (!list->empty) r2h_buf_cat(list->buf, separator, len);
    list->empty = 0;
}

static void append_token(value_list *list, VALUE token);

static int append_token_if(VALUE token, VALUE condition, VALUE data)
{
    if (RTEST(condition)) append_token((value_list *)data, token);
    return ST_CONTINUE;
}

static void append_token(value_list *list, VALUE token)
{
    if (!RTEST(token)) return;

    const int is_array = RB_TYPE_P(token, T_ARRAY);
    if (!is_array && !RB_TYPE_P(token, T_HASH)) {
        append_separator(list, " ", 1);
        append_scalar(list->buf, token);
        return;
    }

    check_nesting(++list->depth);
    if (is_array) {
        for (long i = 0; i < RARRAY_LEN(token); i++) append_token(list, RARRAY_AREF(token, i));
    } else {
        rb_hash_foreach(token, append_token_if, (VALUE)list);
    }
    list->depth--;
}

/*
 * One `property: value` of a style Hash. Property names are dasherized,
 * except custom properties (--gap), whose names are case- and
 * character-sensitive.
 *
 * Names and values are HTML-escaped, so they cannot leave the attribute.
 * They are NOT CSS-escaped: a value holding `;` adds declarations of its own
 * (`red; position: fixed; inset: 0`) and url(...) makes a request. Check
 * user input against a list of allowed values before it gets here.
 */
static int append_declaration(VALUE property, VALUE value, VALUE data)
{
    value_list *list = (value_list *)data;
    VALUE buf = list->buf;

    if (!RTEST(value)) return ST_CONTINUE;

    append_separator(list, "; ", 2);
    VALUE str = r2h_name_to_str(property); /* its to_s may write to buf */
    const long start = RSTRING_LEN(buf);
    r2h_append_escaped(buf, str);

    /* In place, after escaping: no entity contains an underscore. */
    char *name = RSTRING_PTR(buf) + start;
    const long len = RSTRING_LEN(buf) - start;
    if (!R2H_PREFIX(name, len, "--")) {
        for (long i = 0; i < len; i++) {
            if (name[i] == '_') name[i] = '-';
        }
    }
    R2H_BUF_CAT_LIT(buf, ": ");
    append_scalar(buf, value);
    return ST_CONTINUE;
}

static void append_value(VALUE buf, VALUE value)
{
    R2H_BUF_CAT_LIT(buf, "=\"");
    if (RB_TYPE_P(value, T_ARRAY)) {
        value_list list = { buf, 1, 0 };
        append_token(&list, value);
    } else {
        append_scalar(buf, value);
    }
    R2H_BUF_CAT_LIT(buf, "\"");
}

/*
 * class: { active: on } and style: { color: 'red' }, whose name has just been
 * written at `start`. Returns 0, having written nothing, for any other name.
 */
static int append_hash_value(VALUE buf, long start, VALUE hash)
{
    const char *name = RSTRING_PTR(buf) + start;
    const long len = RSTRING_LEN(buf) - start;
    const int is_class = R2H_NAMED(name, len, "class");
    value_list list = { buf, 1, 0 };

    if (!is_class && !R2H_NAMED(name, len, "style")) return 0;

    R2H_BUF_CAT_LIT(buf, "=\"");
    if (is_class) {
        append_token(&list, hash);
    } else {
        rb_hash_foreach(hash, append_declaration, (VALUE)&list);
    }
    if (list.empty) {
        rb_str_set_len(buf, start - 1);
    } else {
        R2H_BUF_CAT_LIT(buf, "\"");
    }
    return 1;
}

static int append_attribute(VALUE key, VALUE value, VALUE data)
{
    const attr_ctx *ctx = (const attr_ctx *)data;
    VALUE buf = ctx->buf;

    if (NIL_P(value)) return ST_CONTINUE;

    const long start = append_name(ctx, key);

    switch (rb_type(value)) {
    case T_TRUE:
        if (has_string_boolean(buf, start)) R2H_BUF_CAT_LIT(buf, "=\"true\"");
        break;
    case T_FALSE:
        if (has_string_boolean(buf, start)) {
            R2H_BUF_CAT_LIT(buf, "=\"false\"");
        } else {
            rb_str_set_len(buf, start - 1);
        }
        break;
    case T_HASH: {
        if (NIL_P(ctx->prefix) && append_hash_value(buf, start, value)) break;

        /* The name just written becomes the prefix of the nested keys. */
        attr_ctx nested = { buf, rb_enc_str_new(RSTRING_PTR(buf) + start, RSTRING_LEN(buf) - start, rb_utf8_encoding()), ctx->depth + 1 };
        rb_str_set_len(buf, start - 1);
        check_nesting(nested.depth);
        rb_hash_foreach(value, append_attribute, (VALUE)&nested);
        RB_GC_GUARD(nested.prefix);
        break;
    }
    default:
        append_value(buf, value);
    }
    return ST_CONTINUE;
}

/* One top-level attribute, by the same rules as r2h_append_attributes. */
void r2h_append_attribute(VALUE buf, VALUE key, VALUE value)
{
    attr_ctx ctx = { buf, Qnil, 0 };
    append_attribute(key, value, (VALUE)&ctx);
}

void r2h_append_attributes(VALUE buf, VALUE attrs)
{
    attr_ctx ctx = { buf, Qnil, 0 };
    rb_hash_foreach(attrs, append_attribute, (VALUE)&ctx);
}
