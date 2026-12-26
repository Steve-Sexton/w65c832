#!/usr/bin/env python3
"""The constant and the shift to divide a 32 bit number by a fixed number with the multiplier.

  python divide_constant.py 10 7        -> the macro lines of test/divide.inc

For a divisor d from 2 to 0xffffffff, and m = 2**k / d rounded up, (n * m) >> k is n // d for each n
from 0 to 2**32 - 1 exactly when e * last < 2**k. Here e = m * d - 2**k, and last is the largest
32 bit n with n % d = d - 1.

Why: n = q * d + r, so n * m / 2**k = q + (r * 2**k + n * e) / (d * 2**k). The floor of this is q when
n * e < (d - r) * 2**k. For r = d - 1 the worst n is last. For a smaller r the right side is at least two
times as large, and n is at most 2 * last + 1. So last decides.

The smallest k from 32 on is used. m then has 32 bits (divide_short) or 33 bits (divide_long, for
example for 7). 0 has no quotient and 1 needs none: both are rejected.
"""
import sys


def constant(d):
    """-> (magic, shift, long). shift is k - 32. With long, magic is m without its bit 32."""
    if not 2 <= d <= 0xFFFFFFFF:
        raise ValueError("the divisor must be from 2 to 0xffffffff")
    last = 2**32 // d * d - 1
    k = 32
    while True:
        m = (2**k + d - 1) // d
        if (m * d - 2**k) * last < 2**k:
            break
        k += 1
    assert m < 2**33
    return m & 0xFFFFFFFF, k - 32, m >= 2**32


def macro(d):
    magic, shift, long = constant(d)
    # The ror of divide_long is one of the shifts.
    return "divide_long(0x%08x, %d, TEMP)" % (magic, shift - 1) if long else "divide_short(0x%08x, %d)" % (magic, shift)


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    for text in sys.argv[1:]:
        try:
            d = int(text, 0)
            print("n / %d:  %s" % (d, macro(d)))
        except ValueError as error:
            sys.exit("%s: %s" % (text, error))
