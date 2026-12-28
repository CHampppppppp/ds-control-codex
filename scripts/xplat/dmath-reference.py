# The high-precision reference for DSBase's DMath (XP-103). Standard library only.
#
#   python scripts/xplat/dmath-reference.py constants
#       the constants in Sources/DSBase/DMath.swift (ln 2, pi/2 in pieces, the tables), as hexadecimal Doubles
#   python scripts/xplat/dmath-reference.py table <rows per function> <seed> <file>
#       a table of inputs and correctly rounded results, the form of Tests/DSBaseTests/Fixtures/math-reference.txt
#       (that file is `table 40 2`); name a larger one in DSBASE_MATH_REFERENCE to measure DMath against it
#
# Every function here is worked out in `decimal` at 80 digits or more from its series; none calls the system's math
# library for a result (math.log and math.exp only pick random inputs).
import math
import struct, sys, random
from decimal import Decimal as D, getcontext, ROUND_HALF_EVEN, ROUND_FLOOR
from fractions import Fraction

getcontext().prec = 110

def _atan_small(x):
    # Taylor, |x| well below 1
    x2 = x * x
    term = x
    total = x
    n = 1
    while True:
        term = -term * x2
        n += 2
        add = term / n
        if abs(add) < D(10) ** -(getcontext().prec + 5):
            break
        total += add
    return total

def _pi():
    return 16 * _atan_small(D(1) / 5) - 4 * _atan_small(D(1) / 239)

PI = _pi()
LN2 = D(2).ln()
LN10 = D(10).ln()

def dec(x):
    # exact Decimal of a float
    return D(Fraction(x).numerator) / D(Fraction(x).denominator)

def to_float(d):
    return float(str(+d))

def bits(x):
    return struct.unpack('<Q', struct.pack('<d', x))[0]

def from_bits(b):
    return struct.unpack('<d', struct.pack('<Q', b))[0]

def hexf(x):
    return float(x).hex()

def hp_exp(x): return dec(x).exp()
def hp_log(x): return dec(x).ln()
def hp_log10(x): return dec(x).log10()

def _sincos(d):
    # d: Decimal. Reduce by 2*pi, then Taylor.
    k = (d / (2 * PI)).to_integral_value(rounding=ROUND_HALF_EVEN)
    r = d - k * 2 * PI
    # halve a few times to speed convergence is unnecessary at this precision
    r2 = r * r
    s = r; term = r; n = 1
    while True:
        term = -term * r2 / ((n + 1) * (n + 2)); n += 2
        if abs(term) < D(10) ** -(getcontext().prec + 5): break
        s += term
    c = D(1); term = D(1); n = 0
    while True:
        term = -term * r2 / ((n + 1) * (n + 2)); n += 2
        if abs(term) < D(10) ** -(getcontext().prec + 5): break
        c += term
    return s, c

def hp_sin(x): return _sincos(dec(x))[0]
def hp_cos(x): return _sincos(dec(x))[1]
def hp_tan(x):
    s, c = _sincos(dec(x)); return s / c

def _atan(d):
    neg = d < 0
    d = abs(d)
    halvings = 0
    while d > D('0.1'):
        d = d / (1 + (1 + d * d).sqrt()); halvings += 1
    a = _atan_small(d) * (2 ** halvings)
    return -a if neg else a

def hp_atan(x): return _atan(dec(x))
def hp_atan2(y, x):
    dy, dx = dec(y), dec(x)
    if dx > 0: return _atan(dy / dx)
    if dx < 0: return _atan(dy / dx) + (PI if dy >= 0 else -PI)
    return PI / 2 if dy > 0 else -PI / 2

def hp_tanh(x):
    e = (2 * dec(x)).exp(); return (e - 1) / (e + 1)
def hp_pow(x, y): return (dec(y) * dec(x).ln()).exp()
def hp_cbrt(x):
    d = dec(x)
    r = (abs(d).ln() / 3).exp()
    return -r if d < 0 else r
def hp_hypot(x, y): return (dec(x) * dec(x) + dec(y) * dec(y)).sqrt()

REF = {'exp': hp_exp, 'log': hp_log, 'log10': hp_log10, 'sin': hp_sin, 'cos': hp_cos, 'tan': hp_tan, 'atan': hp_atan,
       'atan2': hp_atan2, 'tanh': hp_tanh, 'pow': hp_pow, 'cbrt': hp_cbrt, 'hypot': hp_hypot}

def ulps(a, b):
    # distance in units in the last place between two finite doubles of the same sign
    ia, ib = bits(a), bits(b)
    if (ia >> 63) != (ib >> 63):
        return (ia & (2**63 - 1)) + (ib & (2**63 - 1))
    return abs(ia - ib)

def split_const(d, keep_bits):
    # d as hi (keep_bits significant bits, rounded toward zero) + lo (nearest double of the rest)
    f = Fraction(str(d)) if not isinstance(d, Fraction) else d
    import math
    e = math.floor(math.log2(float(f)))
    scale = Fraction(2) ** (keep_bits - 1 - e)
    hi = Fraction(math.floor(f * scale)) / scale
    lo = f - hi
    return float(hi), to_float(D(lo.numerator) / D(lo.denominator))

def constants():
    fr = lambda d: Fraction(str(d))
    print('// ln 2')
    hi, lo = split_const(LN2, 42); print('ln2Hi', hexf(hi), 'ln2Lo', hexf(lo))
    hi, lo = split_const(LN2 / 32, 36); print('ln2Over32Hi', hexf(hi), 'ln2Over32Lo', hexf(lo))
    print('thirtyTwoOverLn2', hexf(to_float(32 / LN2)))
    print('// 2^(j/32) hi, lo')
    for j in range(32):
        v = (LN2 * j / 32).exp()
        h = to_float(v); l = to_float(v - dec(h))
        print('    (%s, %s),' % (hexf(h), hexf(l)))
    print('// pi/2 in pieces of 24 bits')
    rest = fr(PI / 2); pieces = []
    import math
    for i in range(3):
        e = math.floor(math.log2(float(rest)))
        scale = Fraction(2) ** (23 - e)
        p = Fraction(math.floor(rest * scale)) / scale
        pieces.append(float(p)); rest -= p
    pieces.append(to_float(D(rest.numerator) / D(rest.denominator)))
    print('piOver2Pieces', [hexf(p) for p in pieces])
    print('twoOverPi', hexf(to_float(2 / PI)))
    for name, v in [('pi', PI), ('piOver2', PI / 2), ('piOver4', PI / 4), ('threePiOver4', 3 * PI / 4), ('twoPi', 2 * PI)]:
        h = to_float(v); l = to_float(v - dec(h)); print(name, hexf(h), hexf(l))
    print('// atan(k/8) hi, lo')
    for k in range(9):
        v = _atan(D(k) / 8); h = to_float(v); l = to_float(v - dec(h)) if k else 0.0
        print('    (%s, %s),' % (hexf(h), hexf(l)))
    v = 1 / LN10; h = to_float(v); l = to_float(v - dec(h)); print('oneOverLn10', hexf(h), hexf(l))
    print('// 1/n!')
    f = 1
    for n in range(1, 23):
        f *= n
        print('    %2d %s' % (n, hexf(to_float(D(1) / D(f)))))
    print('// 1/(2n+1)')
    for n in range(1, 14):
        print('    %2d %s' % (2 * n + 1, hexf(to_float(D(1) / D(2 * n + 1)))))

def table(n, seed, out):
    global PI, LN2, LN10
    getcontext().prec = 80
    PI = _pi(); LN2 = D(2).ln(); LN10 = D(10).ln()
    rng = random.Random(seed)

    def sign(): return rng.choice((1.0, -1.0))
    def logu(lo, hi): return math.exp(rng.uniform(math.log(lo), math.log(hi)))
    def anyfloat():
        # any normal positive double
        return from_bits((rng.randrange(1, 2047) << 52) | rng.getrandbits(52))
    def nudge(x, steps):
        return from_bits(bits(x) + steps) if x > 0 else -from_bits(bits(-x) + steps)

    def angles():
        c = rng.randrange(4)
        if c == 0: return rng.uniform(-math.pi, math.pi)
        if c == 1: return rng.uniform(-100, 100)
        if c == 2: return sign() * logu(1e-8, 4e8)
        k = rng.randrange(1, 1000000)
        return sign() * nudge(k * (math.pi / 2), rng.randrange(-3, 4))

    def exps():
        c = rng.randrange(4)
        if c == 0: return rng.uniform(-1, 1)
        if c == 1: return rng.uniform(-20, 20)
        if c == 2: return rng.uniform(-708, 709)
        return sign() * logu(1e-20, 1e-1)

    def logs():
        c = rng.randrange(4)
        if c < 2: return anyfloat()
        if c == 2: return 1 + rng.uniform(-0.3, 0.42)
        return 1 + sign() * logu(1e-15, 1e-2)

    def tanhs():
        c = rng.randrange(4)
        if c < 2: return rng.uniform(-1, 1)
        if c == 2: return rng.uniform(-20, 20)
        return sign() * logu(1e-10, 0.5)

    def atans():
        return sign() * logu(1e-10, 1e10) if rng.randrange(2) else rng.uniform(-2, 2)

    def pairs():
        if rng.randrange(2): return sign() * logu(1e-5, 1e5), sign() * logu(1e-5, 1e5)
        return rng.uniform(-1, 1), rng.uniform(-1, 1)

    def pows():
        c = rng.randrange(4)
        if c < 2: return logu(1e-3, 1e3), rng.uniform(-8, 8)
        if c == 2: return rng.uniform(0.5, 2), rng.uniform(-50, 50)
        return logu(1e-2, 1e2), float(rng.randrange(-20, 21))

    def powwide(): return logu(1e-10, 1e10), rng.uniform(-30, 30)

    def cbrts():
        c = rng.randrange(4)
        if c < 2: return sign() * anyfloat()
        if c == 2: return float(rng.randrange(1, 200000) ** 3)
        return rng.uniform(0, 10)

    def hypots():
        if rng.randrange(2): return sign() * logu(1e-10, 1e10), sign() * logu(1e-10, 1e10)
        return rng.uniform(-10, 10), rng.uniform(-10, 10)

    GEN = [('exp', 'exp', exps), ('log', 'log', logs), ('log10', 'log10', logs), ('sin', 'sin', angles), ('cos', 'cos', angles), ('tan', 'tan', angles),
           ('atan', 'atan', atans), ('atan2', 'atan2', pairs), ('tanh', 'tanh', tanhs), ('pow', 'pow', pows), ('powwide', 'pow', powwide),
           ('cbrt', 'cbrt', cbrts), ('hypot', 'hypot', hypots)]

    lines = []
    for label, fn, gen in GEN:
        made = 0
        while made < n:
            args = gen()
            if not isinstance(args, tuple): args = (args,)
            try:
                exact = REF[fn](*args)
            except Exception:
                continue
            if exact == 0: continue
            if not (D('2.3e-308') < abs(exact) < D('1.7e308')): continue
            ref = to_float(exact)
            lines.append(' '.join([label] + ['%016x' % bits(a) for a in args] + ['%016x' % bits(ref)]))
            made += 1
    open(out, 'w', encoding='ascii', newline='\n').write('\n'.join(lines) + '\n')
    print(len(lines), 'rows')

if __name__ == '__main__':
    if len(sys.argv) == 2 and sys.argv[1] == 'constants': constants()
    elif len(sys.argv) == 5 and sys.argv[1] == 'table': table(int(sys.argv[2]), int(sys.argv[3]), sys.argv[4])
    else: sys.exit(__doc__ or 'usage: dmath-reference.py constants | table <rows> <seed> <file>')
