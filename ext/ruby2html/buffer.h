#ifndef RUBY2HTML_BUFFER_H
#define RUBY2HTML_BUFFER_H

#include <string.h>
#include "ruby2html.h"

/*
 * Output buffer primitives. Everything is written straight into the
 * renderer's String: reserve room, memcpy, then commit the new length.
 *
 * A tag makes several small writes, so a write must not cost three libruby
 * calls. The renderer's buffer is practically always a "plain" String: heap
 * allocated, and not frozen, chilled, shared, locked or borrowed. For those
 * the checks and the length update are inlined here. Any other state flag,
 * including one a future Ruby adds, takes the libruby path, which unshares
 * the string or raises.
 */
#define R2H_ALL_USER_FLAGS ((((VALUE)1 << 20) - 1) << RUBY_FL_USHIFT)
#define R2H_STATE_FLAGS \
    ((VALUE)RUBY_FL_FREEZE | \
     (R2H_ALL_USER_FLAGS & ~((VALUE)RUBY_ENCODING_MASK | (VALUE)RUBY_ENC_CODERANGE_MASK)))

/* Where the length is, as probed by extconf.rb: Ruby 3.3 moved it out of as.heap. */
#if defined(HAVE_STRUCT_RSTRING_LEN)
#define R2H_LEN_MEMBER len
#elif defined(HAVE_STRUCT_RSTRING_AS_HEAP_LEN)
#define R2H_LEN_MEMBER as.heap.len
#endif

#if defined(R2H_LEN_MEMBER) && defined(HAVE_STRUCT_RSTRING_AS_HEAP_AUX_CAPA)
static inline int r2h_buf_is_plain(VALUE buf)
{
    return (RBASIC(buf)->flags & R2H_STATE_FLAGS) == (VALUE)RSTRING_NOEMBED;
}

/* The next three are for plain buffers only. */
static inline char *r2h_plain_ptr(VALUE buf)
{
    return RSTRING(buf)->as.heap.ptr;
}

static inline long r2h_plain_capa(VALUE buf)
{
    return RSTRING(buf)->as.heap.aux.capa;
}

static inline void r2h_plain_set_len(VALUE buf, long len)
{
    RSTRING(buf)->R2H_LEN_MEMBER = len;
}
#else
/* A String with another layout, or a probe that failed: libruby does every write. */
static inline int r2h_buf_is_plain(VALUE buf)
{
    return 0;
}

static inline char *r2h_plain_ptr(VALUE buf)
{
    return RSTRING_PTR(buf);
}

static inline long r2h_plain_capa(VALUE buf)
{
    return (long)rb_str_capacity(buf);
}

static inline void r2h_plain_set_len(VALUE buf, long len)
{
    rb_str_set_len(buf, len);
}
#endif

/* End of the bytes that may be written after a r2h_buf_reserve. */
static inline char *r2h_buf_limit(VALUE buf)
{
    if (RB_LIKELY(r2h_buf_is_plain(buf))) return r2h_plain_ptr(buf) + r2h_plain_capa(buf);
    return RSTRING_PTR(buf) + rb_str_capacity(buf);
}

/*
 * Returns a write pointer with room for `n` more bytes. Grows at least 2x
 * because rb_str_modify_expand alone grows to the exact size, which would
 * make a long render quadratic. The string is left unshared and without a
 * coderange, which keeps raw byte writes encoding-correct.
 */
static inline char *r2h_buf_reserve(VALUE buf, long n)
{
    if (RB_LIKELY(r2h_buf_is_plain(buf))) {
        const long len = RSTRING_LEN(buf);
        if (RB_LIKELY(r2h_plain_capa(buf) - len >= n)) {
            ENC_CODERANGE_CLEAR(buf);
            return r2h_plain_ptr(buf) + len;
        }
    }

    const long len = RSTRING_LEN(buf);
    if ((long)rb_str_capacity(buf) - len < n) {
        rb_str_modify_expand(buf, n > len ? n : len);
    } else {
        rb_str_modify(buf);
    }
    return RSTRING_PTR(buf) + len;
}

static inline void r2h_buf_commit(VALUE buf, char *end)
{
    if (RB_LIKELY(r2h_buf_is_plain(buf))) {
        *end = '\0';
        r2h_plain_set_len(buf, end - r2h_plain_ptr(buf));
    } else {
        rb_str_set_len(buf, end - RSTRING_PTR(buf));
    }
}

/*
 * rb_str_cat, inlined when the bytes fit. When they don't, rb_str_cat also
 * grows geometrically, and allows ptr to point into buf. Not for the bytes of
 * a String, which growing can move: r2h_buf_cat_str.
 */
static inline void r2h_buf_cat(VALUE buf, const char *ptr, long len)
{
    if (RB_LIKELY(r2h_buf_is_plain(buf))) {
        const long old_len = RSTRING_LEN(buf);
        if (RB_LIKELY(r2h_plain_capa(buf) - old_len >= len)) {
            char *const end = r2h_plain_ptr(buf) + old_len;
            ENC_CODERANGE_CLEAR(buf);
            memcpy(end, ptr, (size_t)len);
            r2h_buf_commit(buf, end + len);
            return;
        }
    }
    rb_str_cat(buf, ptr, len);
}

/*
 * Appends the bytes [offset, offset + len) of str, another String than buf.
 * Making room can run the GC, whose compaction (Ruby 3.2 and 3.3) moves the
 * bytes of a String into its object if they fit, also when C code holds it.
 */
static inline void r2h_buf_cat_str(VALUE buf, VALUE str, long offset, long len)
{
    char *const out = r2h_buf_reserve(buf, len);

    memcpy(out, RSTRING_PTR(str) + offset, (size_t)len);
    r2h_buf_commit(buf, out + len);
    RB_GC_GUARD(str);
}

/* A new UTF-8 String of those bytes. str may be the buffer. */
static inline VALUE r2h_utf8_copy(VALUE str, long offset, long len)
{
    VALUE copy = rb_utf8_str_new(NULL, len);

    memcpy(RSTRING_PTR(copy), RSTRING_PTR(str) + offset, (size_t)len);
    RB_GC_GUARD(str);
    return copy;
}

#define R2H_BUF_CAT_LIT(buf, lit) r2h_buf_cat((buf), (lit), (long)(sizeof(lit) - 1))

#endif
