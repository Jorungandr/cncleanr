/* Conservative fast path: unsupported inputs return NA for the R parser. */
#include <R.h>
#include <Rinternals.h>
#include <R_ext/Utils.h>
#include <R_ext/Memory.h>
#include <R_ext/Rdynload.h>
#include <R_ext/Visibility.h>
#include <string.h>
#include <float.h>
#include <limits.h>
#include <stdlib.h>
#include <locale.h>
#include <stdint.h>
#include <math.h>
#include <errno.h>

static int digit(unsigned char c) { return c >= '0' && c <= '9'; }

/* Validate before reading each continuation byte, including truncated strings. */
static int utf8_width(const unsigned char *p)
{
    unsigned char lead = p[0];
    int width = lead >= 0xc2 && lead <= 0xdf ? 2 :
        lead >= 0xe0 && lead <= 0xef ? 3 : lead >= 0xf0 && lead <= 0xf4 ? 4 : 0;
    if (!width) Rf_error("Invalid UTF-8 in normalization input.");
    for (int j = 1; j < width; ++j)
        if (!p[j] || (p[j] & 0xc0) != 0x80)
            Rf_error("Invalid UTF-8 in normalization input.");
    if ((lead == 0xe0 && p[1] < 0xa0) || (lead == 0xed && p[1] >= 0xa0) ||
        (lead == 0xf0 && p[1] < 0x90) || (lead == 0xf4 && p[1] >= 0x90))
        Rf_error("Invalid UTF-8 in normalization input.");
    return width;
}

static int ascii_prefix(const char *p, const char *upper)
{
    for (int i = 0; i < 3; ++i)
        if (p[i] != upper[i] && p[i] != upper[i] + ('a' - 'A')) return 0;
    return 1;
}

static double simple_number(const char *text, double header)
{
    const char *p = text;
    int accounting = *p == '(';
    if (accounting) ++p;
    int signed_before = *p == '-' || *p == '+';
    int negative = *p == '-';
    if (signed_before) ++p;
    int currency = 0;
    if (ascii_prefix(p, "RMB") || ascii_prefix(p, "CNY")) currency = 3;
    else if (strncmp(p, "\xc2\xa5", 2) == 0) currency = 2;
    else if (strncmp(p, "\xe4\xba\xba\xe6\xb0\x91\xe5\xb8\x81", 9) == 0) currency = 9;
    p += currency;
    int signed_after = *p == '-' || *p == '+';
    if ((signed_before && signed_after) || (accounting && (signed_before || signed_after)))
        return NA_REAL;
    if (signed_after) { negative = *p == '-'; ++p; }
    const char *number = p;
    int digits = 0;
    while (digit((unsigned char)*p)) { ++p; ++digits; }
    if (*p == '.') {
        ++p;
        const char *fraction = p;
        while (digit((unsigned char)*p)) ++p;
        if (p == fraction) return NA_REAL;
    } else if (!digits) return NA_REAL;
    /* Longer mantissas can carry a decisive digit far beyond the first
       binary64 rounding midpoint. Route them to the bounded converter. */
    if (p - number > 17 + (p - number != digits)) return NA_REAL;
    if (*p == 'e' || *p == 'E') {
        ++p;
        if (*p == '+' || *p == '-') ++p;
        const char *exponent = p;
        while (digit((unsigned char)*p)) ++p;
        if (p == exponent) return NA_REAL;
    }
    if (p - number > 1100) return NA_REAL;
    char *end;
    double value = R_strtod(number, &end);
    if (end != p || !R_FINITE(value)) return NA_REAL;
    double multiplier = 1;
    int explicit_unit = currency != 0;
    if (strncmp(p, "\xe4\xb8\x87\xe4\xba\xbf", 6) == 0) {
        multiplier = 1e12; p += 6; explicit_unit = 1;
    } else if (strncmp(p, "\xe4\xb8\x87", 3) == 0) {
        multiplier = 1e4; p += 3; explicit_unit = 1;
    } else if (strncmp(p, "\xe4\xba\xbf", 3) == 0) {
        multiplier = 1e8; p += 3; explicit_unit = 1;
    } else if (strncmp(p, "\xe5\x8d\x83\xe5\x85\x83", 6) == 0) {
        multiplier = 1e3; p += 3; explicit_unit = 1;
    } else if (strncmp(p, "\xe7\x99\xbe\xe5\x85\x83", 6) == 0) {
        multiplier = 1e2; p += 3; explicit_unit = 1;
    }
    if (strncmp(p, "\xe5\x85\x83", 3) == 0) { p += 3; explicit_unit = 1; }
    int percent = *p == '%';
    if (percent) ++p;
    if (accounting) {
        if (*p != ')') return NA_REAL;
        ++p;
        negative = 1;
    }
    if (*p || (percent && explicit_unit)) return NA_REAL;
    if (R_FINITE(header)) {
        if (percent || (explicit_unit && multiplier != header)) return NA_REAL;
        if (!explicit_unit) multiplier = header;
    }
    /* Subnormal scaling and nonzero underflow need decimal exponent rescue
       in the R fallback. Do not silently accept a rounded-to-zero body. */
    if (value == 0) {
        for (const char *q = number; q < end && *q != 'e' && *q != 'E'; ++q)
            if (*q >= '1' && *q <= '9') return NA_REAL;
    }
    if (value != 0 && value < DBL_MIN) return NA_REAL;
    value *= multiplier;
    if (!R_FINITE(value)) return NA_REAL;
    if (negative) value = -value;
    if (percent) value /= 100;
    if (fabs(value) >= DBL_MAX / 2 || (value != 0 && fabs(value) < DBL_MIN))
        return NA_REAL;
    if (value == 0) {
        for (const char *q = number; q < end && *q != 'e' && *q != 'E'; ++q)
            if (*q >= '1' && *q <= '9') return NA_REAL;
    }
    return value;
}

static SEXP simple_numbers(SEXP text, SEXP header)
{
    if (TYPEOF(text) != STRSXP || TYPEOF(header) != REALSXP || XLENGTH(header) != 1)
        Rf_error("Invalid native parser arguments.");
    R_xlen_t size = XLENGTH(text);
    SEXP values = PROTECT(Rf_allocVector(REALSXP, size));
    double unit = REAL(header)[0];
    void *mark = vmaxget();
    for (R_xlen_t i = 0; i < size; ++i) {
        if (i % 16384 == 0) { vmaxset(mark); R_CheckUserInterrupt(); }
        SEXP cell = PROTECT(STRING_ELT(text, i));
        REAL(values)[i] = cell == NA_STRING || Rf_getCharCE(cell) == CE_BYTES ? NA_REAL :
            simple_number(Rf_translateCharUTF8(cell), unit);
        UNPROTECT(1);
    }
    vmaxset(mark);
    UNPROTECT(1);
    return values;
}

static SEXP normalize_characters(SEXP text, SEXP strip)
{
    if (TYPEOF(text) != STRSXP || TYPEOF(strip) != LGLSXP || XLENGTH(strip) != 1 ||
        LOGICAL(strip)[0] == NA_LOGICAL) Rf_error("Invalid normalization arguments.");
    int strip_spaces = LOGICAL(strip)[0];
    R_xlen_t size = XLENGTH(text);
    /* Output never expands. Size scratch space from the actual translation,
       without assuming two reads of a deferred vector return the same bytes. */
    char local[1024];
    SEXP result = PROTECT(Rf_allocVector(STRSXP, size));
    void *mark = vmaxget();
    for (R_xlen_t i = 0; i < size; ++i) {
        if (i % 16384 == 0) { vmaxset(mark); R_CheckUserInterrupt(); }
        SEXP cell = PROTECT(STRING_ELT(text, i));
        if (cell == NA_STRING) {
            SET_STRING_ELT(result, i, cell);
            UNPROTECT(1);
            continue;
        }
        if (Rf_getCharCE(cell) == CE_BYTES)
            Rf_error("translating strings with bytes encoding is not allowed");
        const unsigned char *p = (const unsigned char *) Rf_translateCharUTF8(cell);
        size_t length = strlen((const char *)p);
        if (length > INT_MAX) Rf_error("Translated string too long.");
        char *buffer = length < sizeof(local) ? local : R_alloc(length + 1, 1);
        char *out = buffer;
        int changed = 0;
        int ascii = 1;
        while (*p) {
            if (*p < 0x80) {
                if (strip_spaces && (*p == ' ' || (*p >= '\t' && *p <= '\r'))) {
                    changed = 1; ++p;
                } else *out++ = (char) *p++;
                continue;
            }
            ascii = 0;
            int width = utf8_width(p);
            if (strip_spaces && p[0] == 0xc2 && p[1] == 0xa0) { changed = 1; p += 2; continue; }
            unsigned int code = 0;
            if (width == 3)
                code = ((p[0] & 0x0f) << 12) | ((p[1] & 0x3f) << 6) | (p[2] & 0x3f);
            if (code == 0xfffe || code == 0xffff)
                Rf_error("Invalid Unicode noncharacter in normalization input.");
            if (strip_spaces && (code == 0x3000 || code == 0x202f)) { changed = 1; p += 3; continue; }
            int replacement = 0;
            if (code >= 0xff10 && code <= 0xff19) replacement = '0' + code - 0xff10;
            else switch (code) {
                case 0xff0d: case 0x2212: case 0xfe63: case 0x2013: replacement = '-'; break;
                case 0xff0e: replacement = '.'; break;
                case 0xff0c: replacement = ','; break;
                case 0xff05: replacement = '%'; break;
                case 0xff0b: replacement = '+'; break;
                case 0xff08: replacement = '('; break;
                case 0xff09: replacement = ')'; break;
                case 0xff1c: replacement = '<'; break;
                case 0xff1e: replacement = '>'; break;
                case 0xff1d: replacement = '='; break;
                case 0xff25: replacement = 'E'; break;
                case 0xff45: replacement = 'e'; break;
            }
            if (replacement) { changed = 1; *out++ = (char) replacement; p += 3; }
            else if (code == 0xffe5) { changed = 1; *out++ = (char) 0xc2; *out++ = (char) 0xa5; p += 3; }
            else { memcpy(out, p, width); out += width; p += width; }
        }
        *out = '\0';
        SET_STRING_ELT(result, i, !changed && (ascii || Rf_getCharCE(cell) == CE_UTF8) ? cell :
            Rf_mkCharCE(buffer, CE_UTF8));
        UNPROTECT(1);
        if (buffer != local) vmaxset(mark);
    }
    vmaxset(mark);
    Rf_setAttrib(result, R_NamesSymbol, Rf_getAttrib(text, R_NamesSymbol));
    UNPROTECT(1);
    return result;
}

/* Compare a normalized positive decimal with an exact binary64 midpoint.
   Midpoints have at most 768 significant decimal digits; 1,100 is ample. */
static int compare_midpoint(const char *digits, size_t length, int exponent,
                            double lower, double upper)
{
    uint64_t integer;
    int power;
    if (!R_FINITE(upper)) {
        integer = UINT64_C(18014398509481983); /* 2^54 - 1 */
        power = 970; /* overflow midpoint: 2^1024 - 2^970 */
    } else {
        int a = 0, b;
        uint64_t left = lower == 0 ? 0 : (uint64_t) ldexp(frexp(lower, &a), 53);
        uint64_t right = (uint64_t) ldexp(frexp(upper, &b), 53);
        if (lower == 0) a = b;
        int common = a < b ? a : b;
        integer = (left << (a - common)) + (right << (b - common));
        power = common - 54;
    }
    if (!integer) Rf_error("Invalid decimal midpoint.");
    while (!(integer & 1)) { integer >>= 1; ++power; }
    unsigned char decimal[1100]; /* least significant digit first */
    size_t used = 0;
    do { decimal[used++] = integer % 10; integer /= 10; } while (integer);
    int scale = power < 0 ? power : 0;
    int multiplier = power < 0 ? 5 : 2;
    int times = power < 0 ? -power : power;
    for (int i = 0; i < times; ++i) {
        int carry = 0;
        for (size_t j = 0; j < used; ++j) {
            int product = decimal[j] * multiplier + carry;
            decimal[j] = product % 10;
            carry = product / 10;
        }
        if (carry) {
            if (used == sizeof(decimal)) Rf_error("Decimal midpoint capacity exceeded.");
            decimal[used++] = carry;
        }
    }
    int boundary_exponent = (int) used + scale - 1;
    if (exponent != boundary_exponent) return(exponent < boundary_exponent ? -1 : 1);
    size_t count = length > used ? length : used;
    for (size_t i = 0; i < count; ++i) {
        int actual = i < length ? digits[i] - '0' : 0;
        int boundary = i < used ? decimal[used - 1 - i] : 0;
        if (actual != boundary) return(actual < boundary ? -1 : 1);
    }
    return 0;
}

/* Standard conversion supplies a nearby candidate, not the rounding oracle:
   some C runtimes discard distant sticky tails. Exact midpoint comparisons
   correct it, only for the bounded long-significand fallback. */
static SEXP decimal_boundary(SEXP text)
{
    if (TYPEOF(text) != STRSXP || XLENGTH(text) != 1)
        Rf_error("Invalid decimal boundary argument.");
    SEXP cell = PROTECT(STRING_ELT(text, 0));
    if (cell == NA_STRING) Rf_error("Invalid decimal boundary argument.");
    const char *input = CHAR(cell);
    size_t length = strlen(input);
    if (length > 1200) Rf_error("Decimal boundary input is not bounded.");
    char digits[1200];
    size_t used = 0;
    if (length < 4 || input[0] < '1' || input[0] > '9' || input[1] != '.')
        Rf_error("Invalid canonical decimal syntax.");
    digits[used++] = input[0];
    const char *p = input + 2;
    while (digit((unsigned char)*p)) digits[used++] = *p++;
    if (*p != 'e') Rf_error("Missing canonical decimal exponent.");
    char *end;
    const char *exponent_start = p + 1;
    if (*exponent_start == '+' || *exponent_start == '-') ++exponent_start;
    if (!digit((unsigned char)*exponent_start)) Rf_error("Invalid canonical decimal exponent.");
    errno = 0;
    long parsed_exponent = strtol(p + 1, &end, 10);
    if (*end || errno == ERANGE || parsed_exponent < -325 || parsed_exponent > 309)
        Rf_error("Invalid canonical decimal exponent.");
    int exponent = (int) parsed_exponent;
    const char *point = localeconv()->decimal_point;
    size_t point_length = strlen(point);
    char *localized = (char *) R_alloc(length + point_length + 1, 1);
    char *out = localized;
    for (const char *p = input; *p; ++p) {
        if (*p == '.') { memcpy(out, point, point_length); out += point_length; }
        else if (digit((unsigned char)*p) || *p == 'e' || *p == '+' || *p == '-') *out++ = *p;
        else Rf_error("Invalid canonical decimal character.");
    }
    *out = '\0';
    double value = strtod(localized, &end);
    if (end == localized || *end) Rf_error("Invalid canonical decimal syntax.");
    if (ISNAN(value) || value < 0) Rf_error("Invalid decimal conversion candidate.");
    for (int attempt = 0; attempt < 8; ++attempt) {
        uint64_t bits;
        memcpy(&bits, &value, sizeof(bits));
        int odd = bits & 1;
        if (value > 0) {
            double previous = nextafter(value, 0);
            int comparison = compare_midpoint(digits, used, exponent, previous, value);
            if (comparison < 0 || (comparison == 0 && odd)) { value = previous; continue; }
        }
        if (R_FINITE(value)) {
            double next = nextafter(value, R_PosInf);
            int comparison = compare_midpoint(digits, used, exponent, value, next);
            if (comparison > 0 || (comparison == 0 && odd)) { value = next; continue; }
        }
        UNPROTECT(1);
        return Rf_ScalarReal(value);
    }
    Rf_error("Decimal conversion candidate is outside the rounding neighborhood.");
    return R_NilValue;
}

extern SEXP cn_csv_block(SEXP, SEXP, SEXP);

static const R_CallMethodDef methods[] = {
    {"csv_block", (DL_FUNC) &cn_csv_block, 3},
    {"simple_numbers", (DL_FUNC) &simple_numbers, 2},
    {"normalize_characters", (DL_FUNC) &normalize_characters, 2},
    {"decimal_boundary", (DL_FUNC) &decimal_boundary, 1},
    {NULL, NULL, 0}
};

void attribute_visible R_init_cncleanr(DllInfo *dll)
{
    R_registerRoutines(dll, NULL, methods, NULL, NULL);
    R_useDynamicSymbols(dll, FALSE);
    R_forceSymbols(dll, TRUE);
}
