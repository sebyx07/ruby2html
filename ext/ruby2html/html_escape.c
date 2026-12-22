/*
 * HTML escaping of & < > " ' (safe for text and for quoted attribute values).
 *
 * Strategy: one pass over 16-byte chunks. A chunk is copied to the output as
 * it is and classified with a vector compare; the escapable bytes in it, if
 * any, are then replaced by walking the bits of the compare mask. Fewer than
 * 16 bytes (most text on a page, and the tail of the rest) are loaded into a
 * zero-padded chunk, so they need no byte loop either. Chunks are always
 * written whole, which is why callers reserve R2H_ESCAPE_ROOM extra bytes.
 */
#include <stdint.h>
#include "buffer.h"

/* What a byte becomes. Eight bytes, so one fixed-size copy writes any of them. */
typedef struct {
    char text[7];
    unsigned char size; /* 0 = not escapable */
} r2h_entity;

static const r2h_entity ENTITIES[256] = {
    ['&'] = { "&amp;", 5 },  ['<'] = { "&lt;", 4 },   ['>'] = { "&gt;", 4 },
    ['"'] = { "&quot;", 6 }, ['\''] = { "&#39;", 5 },
};

#define R2H_CHUNK 16
/* A chunk grows by 5 bytes per byte at most, and its last write may overhang by a chunk. */
#define R2H_ESCAPE_ROOM (R2H_CHUNK * 5 + R2H_CHUNK)
/* escape_html escapes strings up to this length on the C stack. */
#define R2H_ON_STACK 256

static int utf8_index, usascii_index, binary_index;

static inline char *write_entity(char *out, unsigned char c)
{
    const r2h_entity *const entity = &ENTITIES[c];

    memcpy(out, entity, sizeof(*entity));
    return out + entity->size;
}

/*
 * Makes room for n bytes at out, the end of what is written to buf, and
 * returns that end, which has moved. Allocating can run the GC, whose
 * compaction may move the bytes of any String, a guarded one included:
 * callers must take the source's RSTRING_PTR again.
 */
static char *grow(VALUE buf, char *out, const char **limit, long n)
{
    r2h_buf_commit(buf, out);
    out = r2h_buf_reserve(buf, n);
    *limit = r2h_buf_limit(buf);
    return out;
}

/*
 * The vector part: SSE2 is part of every x86_64 and NEON of every arm64
 * target. Anything else takes the byte loop at the end.
 *
 * The escapable bytes pair up so three compares cover all five:
 * 0x26 '&' | 1 == 0x27 '\''   0x3C '<' | 2 == 0x3E '>'   0x22 '"'.
 */
#if !defined(R2H_NO_SIMD) && defined(__SSE2__) && defined(__x86_64__)
#include <emmintrin.h>
#define R2H_SIMD 1

typedef __m128i r2h_vec;
typedef unsigned r2h_mask; /* bit i: byte i is escapable */
#define R2H_FIRST(mask) __builtin_ctz(mask)

static inline r2h_vec load_vec(const char *p)
{
    return _mm_loadu_si128((const __m128i *)p);
}

/* The low byte of `low` is byte 0. */
static inline r2h_vec vec_from(uint64_t low, uint64_t high)
{
    return _mm_set_epi64x((long long)high, (long long)low);
}

static inline void store_vec(char *out, r2h_vec v)
{
    _mm_storeu_si128((__m128i *)out, v);
}

/* v without its first n bytes (1 to 16), zeros moving in at the end. */
static inline r2h_vec drop_bytes(r2h_vec v, long n)
{
    /* SSE2 shifts the halves separately; a count over 63, such as a negative one, gives 0. */
    const __m128i high = _mm_srli_si128(v, 8);
    const __m128i within = _mm_srl_epi64(v, _mm_cvtsi64_si128(8 * n));
    const __m128i across = _mm_or_si128(_mm_sll_epi64(high, _mm_cvtsi64_si128(64 - 8 * n)),
                                        _mm_srl_epi64(high, _mm_cvtsi64_si128(8 * n - 64)));
    return _mm_or_si128(within, across);
}

static inline r2h_mask escapable(r2h_vec v)
{
    const __m128i amp = _mm_cmpeq_epi8(_mm_or_si128(v, _mm_set1_epi8(1)), _mm_set1_epi8(0x27));
    const __m128i ang = _mm_cmpeq_epi8(_mm_or_si128(v, _mm_set1_epi8(2)), _mm_set1_epi8(0x3E));
    const __m128i quot = _mm_cmpeq_epi8(v, _mm_set1_epi8(0x22));
    return (unsigned)_mm_movemask_epi8(_mm_or_si128(_mm_or_si128(amp, ang), quot));
}

#elif !defined(R2H_NO_SIMD) && defined(__ARM_NEON) && defined(__aarch64__) && defined(__AARCH64EL__)
#include <arm_neon.h>
#define R2H_SIMD 1

typedef uint8x16_t r2h_vec;
typedef uint64_t r2h_mask; /* bit 4i + 3: byte i is escapable */
#define R2H_FIRST(mask) (__builtin_ctzll(mask) >> 2)

static inline r2h_vec load_vec(const char *p)
{
    return vld1q_u8((const uint8_t *)p);
}

static inline r2h_vec vec_from(uint64_t low, uint64_t high)
{
    return vcombine_u8(vcreate_u8(low), vcreate_u8(high));
}

static inline void store_vec(char *out, r2h_vec v)
{
    vst1q_u8((uint8_t *)out, v);
}

static inline r2h_vec drop_bytes(r2h_vec v, long n)
{
    static const uint8_t positions[16] = { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 };
    /* A table lookup gives 0 for an index over 15. */
    return vqtbl1q_u8(v, vaddq_u8(vld1q_u8(positions), vdupq_n_u8((uint8_t)n)));
}

static inline r2h_mask escapable(r2h_vec v)
{
    const uint8x16_t amp = vceqq_u8(vorrq_u8(v, vdupq_n_u8(1)), vdupq_n_u8(0x27));
    const uint8x16_t ang = vceqq_u8(vorrq_u8(v, vdupq_n_u8(2)), vdupq_n_u8(0x3E));
    const uint8x16_t quot = vceqq_u8(v, vdupq_n_u8(0x22));
    const uint8x16_t any = vorrq_u8(vorrq_u8(amp, ang), quot);
    /* NEON has no movemask: narrow each byte to a nibble and keep one bit of it. */
    const uint8x8_t nibbles = vshrn_n_u16(vreinterpretq_u16_u8(any), 4);
    return vget_lane_u64(vreinterpret_u64_u8(nibbles), 0) & 0x8888888888888888ULL;
}
#endif

#ifdef R2H_SIMD
/* p[0, n) for 0 < n < 16, zero-padded. Two overlapping loads: never reads outside those n bytes. */
static inline r2h_vec load_short(const char *p, long n)
{
    if (n >= 8) {
        uint64_t head, tail;
        memcpy(&head, p, 8);
        memcpy(&tail, p + n - 8, 8);
        /* tail >> (64 - s) for a shift s of 0 to 56 bits; shifting by 64 is undefined. */
        return vec_from(head, tail >> 1 >> (63 - 8 * (n - 8)));
    }
    if (n >= 4) {
        uint32_t head, tail;
        memcpy(&head, p, 4);
        memcpy(&tail, p + n - 4, 4);
        return vec_from((uint64_t)tail << 8 * (n - 4) | head, 0);
    }
    const unsigned char *const b = (const unsigned char *)p;
    return vec_from((uint64_t)b[n - 1] << 8 * (n - 1) | (uint64_t)b[n / 2] << 8 * (n / 2) | b[0], 0);
}

/*
 * Writes the first n bytes of v, escaped, and returns their end. v holds
 * the bytes at p, zero-padded if n < 16. After each entity the rest of the
 * chunk is written again behind it; with `more` that is reloaded, which is
 * cheaper than shifting v but reads p[0, 32).
 */
static inline char *escape_chunk(char *out, const char *p, r2h_vec v, r2h_mask mask, long n, int more)
{
    long done = 0;

    store_vec(out, v);
    for (; mask; mask &= mask - 1) {
        const long at = R2H_FIRST(mask);
        out = write_entity(out + at - done, (unsigned char)p[at]);
        done = at + 1;
        store_vec(out, more ? load_vec(p + done) : drop_bytes(v, done));
    }
    return out + n - done;
}

static inline int is_clean(const char *p, long len)
{
    if (len < R2H_CHUNK) return len == 0 || !escapable(load_short(p, len));

    const char *const last = p + len - R2H_CHUNK;
    for (; p < last; p += R2H_CHUNK) {
        if (escapable(load_vec(p))) return 0;
    }
    return !escapable(load_vec(last));
}

/*
 * Writes the first len bytes of str, escaped, at out, the end of buf, and
 * returns their end. The caller has reserved len + reserve bytes there;
 * reserve is R2H_ESCAPE_ROOM plus what the caller writes next, for which
 * there is still room on return. buf grows when the escapes need more.
 * Without a buf (0) out must have room for the worst case,
 * len * 6 + R2H_ESCAPE_ROOM.
 */
static inline char *escape_into(VALUE buf, char *out, VALUE str, long len, long reserve)
{
    const char *p = RSTRING_PTR(str);
    r2h_vec v;

    if (len >= R2H_CHUNK) {
        const long total = len;
        const char *limit = buf ? r2h_buf_limit(buf) : NULL;
        do {
            v = load_vec(p);
            const r2h_mask mask = escapable(v);
            if (RB_LIKELY(!mask)) {
                store_vec(out, v);
                out += R2H_CHUNK;
            } else {
                out = escape_chunk(out, p, v, mask, R2H_CHUNK, len >= 2 * R2H_CHUNK);
            }
            p += R2H_CHUNK;
            len -= R2H_CHUNK;
            if (RB_UNLIKELY(mask && buf && limit - out < len + reserve)) {
                out = grow(buf, out, &limit, len + reserve);
                p = RSTRING_PTR(str) + total - len;
            }
        } while (len >= R2H_CHUNK);
        if (len == 0) return out;
        v = drop_bytes(load_vec(p + len - R2H_CHUNK), R2H_CHUNK - len);
    } else {
        if (len == 0) return out;
        v = load_short(p, len);
    }
    return escape_chunk(out, p, v, escapable(v), len, 0);
}
#else
static inline long clean_run(const char *p, long len)
{
    long i = 0;
    while (i < len && !ENTITIES[(unsigned char)p[i]].size) i++;
    return i;
}

static inline int is_clean(const char *p, long len)
{
    return clean_run(p, len) == len;
}

/* Same contract as the vector version. */
static inline char *escape_into(VALUE buf, char *out, VALUE str, long len, long reserve)
{
    const char *p = RSTRING_PTR(str);
    const char *limit = buf ? r2h_buf_limit(buf) : NULL;
    long done = 0;

    for (;;) {
        const long run = clean_run(p + done, len - done);
        memcpy(out, p + done, (size_t)run);
        out += run;
        done += run;
        if (done == len) return out;
        out = write_entity(out, (unsigned char)p[done++]);
        if (RB_UNLIKELY(buf && limit - out < len - done + reserve)) {
            out = grow(buf, out, &limit, len - done + reserve);
            p = RSTRING_PTR(str);
        }
    }
}
#endif

/* Reservations add to the length; only reachable on 32-bit platforms. */
static inline void check_escaped_size(long len)
{
    if (RB_UNLIKELY(len > LONG_MAX / 2)) rb_raise(rb_eArgError, "string too large to escape");
}

/*
 * The output buffer is UTF-8. UTF-8, US-ASCII and ASCII-only strings are
 * copied byte for byte. Binary strings, and US-ASCII strings with non-ASCII
 * bytes, are assumed to hold UTF-8 bytes (what 1.x did). Anything else is
 * transcoded, which raises if it can't be.
 */
VALUE r2h_utf8_compatible(VALUE str)
{
    const int index = ENCODING_GET_INLINED(str);

    if (index == utf8_index || index == usascii_index || index == binary_index) return str;
    if (rb_enc_str_asciionly_p(str)) return str;
    return rb_str_encode(str, rb_enc_from_encoding(rb_utf8_encoding()), 0, Qnil);
}

/*
 * Markup around escaped text: len bytes at ptr, which no GC moves, or when str
 * is set its bytes from skip on. Those are looked up when they are copied,
 * because making room can run the GC (see grow).
 */
typedef struct {
    const char *ptr;
    VALUE str; /* 0: none */
    long skip;
    long len;
} markup;

static inline void copy_markup(char *out, const markup *m)
{
    if (m->len) memcpy(out, m->str ? RSTRING_PTR(m->str) + m->skip : m->ptr, (size_t)m->len);
}

/*
 * Appends before + escaped(str) + after with a single buffer reservation:
 * a whole `<li>text</li>` costs one capacity check instead of three.
 */
static inline void append_wrapped(VALUE buf, const markup before, VALUE str, const markup after)
{
    str = r2h_utf8_compatible(str);
    /* Growing buf would free the bytes we are reading if they are the same string. */
    if (str == buf) str = rb_str_dup(str);

    const long len = RSTRING_LEN(str), reserve = R2H_ESCAPE_ROOM + after.len;
    check_escaped_size(len);
    char *out = r2h_buf_reserve(buf, before.len + len + reserve);
    copy_markup(out, &before);
    out = escape_into(buf, out + before.len, str, len, reserve);
    copy_markup(out, &after);
    r2h_buf_commit(buf, out + after.len);
    RB_GC_GUARD(str);
}

/* before and after are static, or on the C stack. */
void r2h_append_escaped_wrapped(VALUE buf, const char *before, long before_len, VALUE str,
                                const char *after, long after_len)
{
    append_wrapped(buf, (markup){ before, 0, 0, before_len }, str, (markup){ after, 0, 0, after_len });
}

/* The same between two frozen Strings: before without its first skip bytes, and after, which may be nil. */
void r2h_append_escaped_between(VALUE buf, VALUE before, long skip, VALUE str, VALUE after)
{
    append_wrapped(buf, (markup){ NULL, before, skip, RSTRING_LEN(before) - skip }, str,
                   (markup){ NULL, after, 0, NIL_P(after) ? 0 : RSTRING_LEN(after) });
    RB_GC_GUARD(before);
    RB_GC_GUARD(after);
}

void r2h_append_escaped(VALUE buf, VALUE str)
{
    r2h_append_escaped_wrapped(buf, NULL, 0, str, NULL, 0);
}

void r2h_append_raw(VALUE buf, VALUE str)
{
    str = r2h_utf8_compatible(str);
    if (str == buf) str = rb_str_dup(str);
    r2h_buf_cat_str(buf, str, 0, RSTRING_LEN(str));
}

/*
 * Binary input, and US-ASCII input with non-ASCII bytes (a read under
 * LANG=C), hold UTF-8 bytes (see r2h_utf8_compatible): escape_html labels
 * the result UTF-8.
 */
static int holds_utf8_bytes(VALUE str)
{
    const int index = ENCODING_GET_INLINED(str);
    return index == binary_index || (index == usascii_index && !rb_enc_str_asciionly_p(str));
}

/*
 * Ruby2html::Native.escape_html(obj) -> String
 *
 * Never returns the caller's own mutable string: callers may mutate the
 * result. Frozen input with nothing to escape is returned as is.
 */
static VALUE native_escape_html(VALUE mod, VALUE obj)
{
    VALUE str = r2h_utf8_compatible(rb_obj_as_string(obj));
    const long len = RSTRING_LEN(str);
    const int clean = is_clean(RSTRING_PTR(str), len);
    const int binary = holds_utf8_bytes(str);

    if (clean) {
        if (!binary) return OBJ_FROZEN(str) ? str : rb_str_dup(str);
        VALUE copy = rb_str_dup(str);
        rb_enc_associate(copy, rb_utf8_encoding());
        return copy;
    }

    check_escaped_size(len);
    rb_encoding *const enc = binary ? rb_utf8_encoding() : rb_enc_get(str);
    VALUE result;
    if (len <= R2H_ON_STACK) {
        /* By way of the stack: a String of the exact size costs less to allocate than one with room to spare. */
        char escaped[R2H_ON_STACK * 6 + R2H_ESCAPE_ROOM];
        const char *const end = escape_into(0, escaped, str, len, R2H_ESCAPE_ROOM);
        result = rb_enc_str_new(escaped, end - escaped, enc);
    } else {
        result = rb_str_buf_new(len + len / 4 + R2H_ESCAPE_ROOM);
        rb_enc_associate(result, enc);
        r2h_buf_commit(result, escape_into(result, RSTRING_PTR(result), str, len, R2H_ESCAPE_ROOM));
    }
    RB_GC_GUARD(str);
    return result;
}

void r2h_init_escape(VALUE native)
{
    utf8_index = rb_utf8_encindex();
    usascii_index = rb_usascii_encindex();
    binary_index = rb_ascii8bit_encindex();

    rb_define_singleton_method(native, "escape_html", native_escape_html, 1);
}
