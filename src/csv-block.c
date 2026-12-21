#include <R.h>
#include <Rinternals.h>

/* The three supported encodings share ASCII delimiter and quote bytes.
   Preserve the state across blocks, including a split CRLF or doubled quote. */
enum mode { START, PLAIN, QUOTED, CLOSED };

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
        XLENGTH(previous) != 5)
        Rf_error("Invalid CSV scanner arguments.");
    SEXP next = PROTECT(Rf_duplicate(previous));
    double *state = REAL(next);
    const unsigned char *bytes = RAW(block);
    unsigned char sep = RAW(delimiter)[0];
    R_xlen_t n = XLENGTH(block);
    for (R_xlen_t i = 0; i < n; i++) {
        unsigned char c = bytes[i];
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
    if (!n) {
        if (state[0] == QUOTED)
            Rf_error("CSV record %.0f, field %.0f: unterminated quoted field.", state[1], state[2]);
        if (state[0] != START || state[2] > 1) check_width(state);
    }
    UNPROTECT(1);
    return next;
}
