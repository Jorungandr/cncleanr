#include <R.h>
#include <Rinternals.h>
#include <R_ext/Utils.h>

/* The three supported encodings share ASCII delimiter and quote bytes.
   Preserve the state across blocks, including a split CRLF or doubled quote. */
enum mode { START, PLAIN, QUOTED, CLOSED };

/* Text connections can silently discard a partial final character. Retain
   only the continuation state across blocks, never a pointer into R memory. */
static int continuation(unsigned char c, int pending, int gb)
{
    if (gb) {
        if (!pending) return c >= 0x81 && c <= 0xfe ? 1 : -1;
        if (pending == 2) return c >= 0x81 && c <= 0xfe ? 3 : -1;
        if (c >= '0' && c <= '9') return pending == 1 ? 2 : 0;
        return pending == 1 && c >= 0x40 && c != 0x7f && c <= 0xfe ? 0 : -1;
    }
    if (pending) {
        if (c < 0x80 || c > 0xbf) return -1;
        switch (pending) {
        case 4: return c >= 0xa0 ? 1 : -1; /* E0 */
        case 5: return c <= 0x9f ? 1 : -1; /* ED */
        case 6: return c >= 0x90 ? 2 : -1; /* F0 */
        case 7: return c <= 0x8f ? 2 : -1; /* F4 */
        default: return pending - 1;
        }
    }
    if (c < 0xc2 || c > 0xf4) return -1;
    if (c < 0xe0) return 1;
    if (c < 0xf0) return c == 0xe0 ? 4 : c == 0xed ? 5 : 2;
    return c == 0xf0 ? 6 : c == 0xf4 ? 7 : 3;
}

static void check_width(double *state)
{
    if (state[3] == 0) state[3] = state[2];
    if (state[3] != state[2])
        Rf_error("CSV record %.0f, field %.0f: expected %.0f fields.",
                 state[1], state[2], state[3]);
    state[1]++;
    state[2] = 1;
}

SEXP cn_csv_block(SEXP block, SEXP delimiter, SEXP previous)
{
    if (TYPEOF(block) != RAWSXP || TYPEOF(delimiter) != RAWSXP ||
        XLENGTH(delimiter) != 1 || TYPEOF(previous) != REALSXP ||
        XLENGTH(previous) != 7)
        Rf_error("Invalid CSV scanner arguments.");
    SEXP next = PROTECT(Rf_duplicate(previous));
    double *state = REAL(next);
    const unsigned char *bytes = RAW(block);
    unsigned char sep = RAW(delimiter)[0];
    R_xlen_t n = XLENGTH(block);
    for (int j = 0; j < 7; ++j)
        if (!R_FINITE(state[j]) || state[j] < 0 || state[j] != floor(state[j]))
            Rf_error("Invalid CSV scanner state.");
    if (state[0] > CLOSED || !state[1] || !state[2] || state[4] > 1 ||
        state[5] > 2 || state[6] > (state[5] == 1 ? 7 : state[5] == 2 ? 3 : 0))
        Rf_error("Invalid CSV scanner state.");
    int codec = (int)state[5], pending = (int)state[6];
    for (R_xlen_t i = 0; i < n; i++) {
        if (i % 1048576 == 0) R_CheckUserInterrupt();
        unsigned char c = bytes[i];
        if (codec && (pending || c >= 0x80)) {
            pending = continuation(c, pending, codec == 2);
            if (pending < 0)
                Rf_error("CSV record %.0f, field %.0f: invalid %s sequence.",
                         state[1], state[2], codec == 1 ? "UTF-8" : "GB18030");
        }
        if (!c) Rf_error("CSV record %.0f, field %.0f: embedded NUL.", state[1], state[2]);
        if (state[4]) {
            state[4] = 0;
            if (c == '\n') continue;
        }
        if (state[0] == QUOTED) {
            if (c == '"') state[0] = CLOSED;
        } else if (c == '\r' || c == '\n') {
            if (state[0] != START || state[2] > 1) check_width(state);
            state[0] = START;
            state[4] = c == '\r';
        } else if (c == sep) {
            state[2]++;
            state[0] = START;
        } else if (c == '"') {
            if (state[0] == PLAIN)
                Rf_error("CSV record %.0f, field %.0f: unexpected quote.", state[1], state[2]);
            state[0] = QUOTED;
        } else {
            if (state[0] == CLOSED)
                Rf_error("CSV record %.0f, field %.0f: text after closing quote.", state[1], state[2]);
            state[0] = PLAIN;
        }
    }
    state[6] = pending;
    if (!n) {
        if (pending)
            Rf_error("CSV record %.0f, field %.0f: incomplete %s sequence.",
                     state[1], state[2], codec == 1 ? "UTF-8" : "GB18030");
        if (state[0] == QUOTED)
            Rf_error("CSV record %.0f, field %.0f: unterminated quoted field.", state[1], state[2]);
        if (state[0] != START || state[2] > 1) check_width(state);
    }
    UNPROTECT(1);
    return next;
}
