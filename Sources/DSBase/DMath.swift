// Deterministic math in plain Swift (XP-103).
//
// Addition, subtraction, multiplication, division and the square root give the same bits on every system: IEEE 754
// says what they are. `sin`, `exp`, `pow` and the rest of the system's math library do not: each system rounds them
// its own way. Whatever has to come out the same on macOS and on Windows (a replay's reference answers, a synthesised
// waveform, a theme's geometry) calls these instead. They are built from the exact operations only, in a fixed order,
// so the result is the same bits everywhere; they are within one unit in the last place of the true value, which
// Tests/DSBaseTests/DMathTests.swift holds them to against a table worked out at high precision.
//
// Nothing in this file imports anything.

package enum DMath {
    // MARK: - Exponential

    /// e to the power x.
    package static func exp(_ x: Double) -> Double {
        if x.isNaN { return x }
        if x > 710 { return .infinity }
        if x < -746 { return 0 }
        return exp(x, plus: 0)
    }

    /// exp(x + tail) for a small tail, x within range. x = k·(ln 2 / 32) + r; the result is 2^(k/32) from a table of
    /// 32, times e^r from a short series.
    private static func exp(_ x: Double, plus tail: Double) -> Double {
        let k = (x * thirtyTwoOverLn2).rounded(.toNearestOrEven)
        let n = Int(k)
        let r = ((x - k * ln2Over32Hi) - k * ln2Over32Lo) + tail
        let p = r + r * r * (1.0 / 2.0 + r * (1.0 / 6.0 + r * (1.0 / 24.0 + r * (1.0 / 120.0 + r * (1.0 / 720.0)))))
        let (hi, lo) = twoToTheThirtySeconds[n & 31]
        return Double(sign: .plus, exponent: n >> 5, significand: hi + (lo + (hi + lo) * p))
    }

    // MARK: - Logarithms

    /// The natural logarithm.
    package static func log(_ x: Double) -> Double {
        if x.isNaN || x < 0 { return .nan }
        if x == 0 { return -.infinity }
        if x == .infinity { return x }
        return logParts(x).0
    }

    /// The logarithm to base 10. Exact for the powers of ten a Double holds exactly.
    package static func log10(_ x: Double) -> Double {
        if x.isNaN || x < 0 { return .nan }
        if x == 0 { return -.infinity }
        if x == .infinity { return x }
        let (hi, lo) = logParts(x)
        let (product, error) = twoProduct(hi, oneOverLn10Hi)
        return product + (error + (hi * oneOverLn10Lo + lo * oneOverLn10Hi))
    }

    /// log(x) for a finite x above zero, as two parts whose sum is closer than a Double can say.
    /// x = 2^e · m with m between √½ and √2; log(m) = f − s·(f − R) where f = m − 1, s = f / (2 + f) and
    /// R = 2s²/3 + 2s⁴/5 + … (from log((1+s)/(1−s)) = 2s + 2s³/3 + …).
    private static func logParts(_ x: Double) -> (Double, Double) {
        var e = Int(x.exponent)
        var m = x.significand
        if m > 0x1.6a09e667f3bcdp+0 { m *= 0.5; e += 1 }
        let f = m - 1
        let s = f / (2 + f)
        let z = s * s
        let r = z * (2.0 / 3.0 + z * (2.0 / 5.0 + z * (2.0 / 7.0 + z * (2.0 / 9.0 + z * (2.0 / 11.0 + z * (2.0 / 13.0 + z * (2.0 / 15.0
            + z * (2.0 / 17.0 + z * (2.0 / 19.0 + z * (2.0 / 21.0 + z * (2.0 / 23.0 + z * (2.0 / 25.0))))))))))))
        let k = Double(e)
        let (hi, error) = twoSum(k * ln2Hi, f)
        return fastTwoSum(hi, error + (k * ln2Lo - s * (f - r)))
    }

    /// log(x) as `logParts` gives it, carried in two parts all the way through (s, s², the first term of R and the
    /// product each as a Double and what it could not hold), so that the sum is good to about 2⁻⁶⁴. `pow` multiplies
    /// the logarithm by its exponent, and the error with it.
    private static func preciseLogParts(_ x: Double) -> (Double, Double) {
        var e = Int(x.exponent)
        var m = x.significand
        if m > 0x1.6a09e667f3bcdp+0 { m *= 0.5; e += 1 }
        let f = m - 1
        let (dHi, dLo) = fastTwoSum(2, f)
        let sHi = f / dHi
        let (quotientBack, quotientError) = twoProduct(sHi, dHi)
        let sLo = (((f - quotientBack) - quotientError) - sHi * dLo) / dHi
        let (square, squareError) = twoProduct(sHi, sHi)
        let (zHi, zLo) = fastTwoSum(square, squareError + 2 * sHi * sLo)
        let (first, firstError) = twoProduct(zHi, 0x1.5555555555555p-1)
        let rest = zHi * zHi * (2.0 / 5.0 + zHi * (2.0 / 7.0 + zHi * (2.0 / 9.0 + zHi * (2.0 / 11.0 + zHi * (2.0 / 13.0 + zHi * (2.0 / 15.0
            + zHi * (2.0 / 17.0 + zHi * (2.0 / 19.0 + zHi * (2.0 / 21.0 + zHi * (2.0 / 23.0 + zHi * (2.0 / 25.0)))))))))))
        let (rHi, rLo) = fastTwoSum(first, (firstError + (zHi * 0x1.5555555555555p-55 + zLo * 0x1.5555555555555p-1)) + rest)
        let (gap, gapError) = twoSum(f, -rHi)
        let (gHi, gLo) = fastTwoSum(gap, gapError - rLo)
        let (term, termError) = twoProduct(sHi, gHi)
        let (tHi, tLo) = fastTwoSum(term, termError + (sHi * gLo + sLo * gHi))
        let k = Double(e)
        let (whole, wholeError) = twoSum(k * ln2Hi, f)
        let (sum, sumError) = twoSum(whole, -tHi)
        return fastTwoSum(sum, (wholeError + sumError) + (k * ln2Lo - tLo))
    }

    // MARK: - Powers and roots

    /// x to the power y, with the special cases of IEEE 754 (anything to the power 0 is 1; a negative number to a
    /// power that is not whole is not a number; …). A whole power is exact whenever the result is.
    package static func pow(_ x: Double, _ y: Double) -> Double {
        if y == 0 || x == 1 { return 1 }
        if x.isNaN || y.isNaN { return .nan }
        let whole = y == y.rounded(.towardZero)
        let odd = whole && abs(y) < 0x1p53 && Int64(y) & 1 == 1
        if y.isInfinite {
            let a = abs(x)
            if a == 1 { return 1 }
            return (a > 1) == (y > 0) ? .infinity : 0
        }
        if x == 0 {
            if y < 0 { return odd && x.sign == .minus ? -.infinity : .infinity }
            return odd ? x : 0
        }
        if x.isInfinite {
            if y < 0 { return odd && x < 0 ? -0.0 : 0 }
            return odd && x < 0 ? -.infinity : .infinity
        }
        if x < 0, !whole { return .nan }
        let magnitude = positivePower(abs(x), y, whole: whole)
        return x < 0 && odd ? -magnitude : magnitude
    }

    private static func positivePower(_ a: Double, _ y: Double, whole: Bool) -> Double {
        if y == 1 { return a }
        if y == 2 { return a * a }
        if y == 0.5 { return a.squareRoot() }
        if whole, abs(y) <= 1024, let exact = wholePower(a, Int(y)) { return exact }
        let (logHi, logLo) = preciseLogParts(a)
        if abs(y) > 0x1p64 { return exp(y * logHi) }
        let (product, error) = twoProduct(y, logHi)
        if product > 710 { return .infinity }
        if product < -746 { return 0 }
        return exp(product, plus: error + y * logLo)
    }

    /// a to a whole power by squaring, carried in two Doubles so that the last step rounds once. Nil when it leaves
    /// the range on the way, which the general path handles.
    private static func wholePower(_ a: Double, _ n: Int) -> Double? {
        var (hi, lo) = (1.0, 0.0)
        var (baseHi, baseLo) = (a, 0.0)
        var left = n.magnitude
        while left > 0 {
            if left & 1 == 1 { (hi, lo) = times(hi, lo, baseHi, baseLo) }
            left >>= 1
            if left > 0 { (baseHi, baseLo) = times(baseHi, baseLo, baseHi, baseLo) }
            guard hi.isFinite, hi != 0, baseHi.isFinite, baseHi != 0 else { return nil }
        }
        if abs(hi) < 0x1p-960 || abs(hi) > 0x1p960 { return nil }
        if n > 0 { return hi + lo }
        // The reciprocal of hi + lo, corrected once.
        let first = 1 / hi
        let (product, error) = twoProduct(hi, first)
        return first + first * (((1 - product) - error) - lo * first)
    }

    /// (a + al) · (b + bl), as two Doubles.
    private static func times(_ a: Double, _ al: Double, _ b: Double, _ bl: Double) -> (Double, Double) {
        let (product, error) = twoProduct(a, b)
        return fastTwoSum(product, error + (a * bl + al * b))
    }

    /// The cube root.
    package static func cbrt(_ x: Double) -> Double {
        if x.isNaN || x.isInfinite || x == 0 { return x }
        let a = abs(x)
        // a = m · 2^(3q) with m in [1, 8): the root of m, then one step of Newton's method, then 2^q.
        let e = Int(a.exponent)
        let q = (e - ((e % 3) + 3) % 3) / 3
        let m = Double(sign: .plus, exponent: e - 3 * q, significand: a.significand)
        var t = exp(logParts(m).0 / 3)
        t -= (t * t * t - m) / (3 * t * t)
        let root = Double(sign: .plus, exponent: q, significand: t)
        return x < 0 ? -root : root
    }

    /// √(x² + y²), without overflowing on the way.
    package static func hypot(_ x: Double, _ y: Double) -> Double {
        if x.isInfinite || y.isInfinite { return .infinity }
        if x.isNaN || y.isNaN { return .nan }
        var a = abs(x), b = abs(y)
        if a < b { swap(&a, &b) }
        if a == 0 { return 0 }
        let e = Int(a.exponent)
        if e > 500 || e < -500 {
            let down = Double(sign: .plus, exponent: -e, significand: 1)
            a *= down; b *= down
            return Double(sign: .plus, exponent: e, significand: (a * a + b * b).squareRoot())
        }
        return (a * a + b * b).squareRoot()
    }

    // MARK: - Circular functions

    /// The sine of x radians. Exact reduction up to about 4·10⁸; beyond that the angle is first taken modulo the
    /// Double nearest 2π, and only the first digits hold.
    package static func sin(_ x: Double) -> Double {
        if x.isNaN || x.isInfinite { return .nan }
        if abs(x) < 0x1p-27 { return x }
        let (quadrant, r, tail) = reduce(x)
        switch quadrant {
        case 0: return sinKernel(r, tail)
        case 1: return cosKernel(r, tail)
        case 2: return -sinKernel(r, tail)
        default: return -cosKernel(r, tail)
        }
    }

    /// The cosine of x radians. See `sin` for the range.
    package static func cos(_ x: Double) -> Double {
        if x.isNaN || x.isInfinite { return .nan }
        let (quadrant, r, tail) = reduce(x)
        switch quadrant {
        case 0: return cosKernel(r, tail)
        case 1: return -sinKernel(r, tail)
        case 2: return -cosKernel(r, tail)
        default: return sinKernel(r, tail)
        }
    }

    /// The tangent of x radians. See `sin` for the range.
    package static func tan(_ x: Double) -> Double {
        if x.isNaN || x.isInfinite { return .nan }
        if abs(x) < 0x1p-27 { return x }
        let (quadrant, r, tail) = reduce(x)
        let s = sinParts(r, tail), c = cosParts(r, tail)
        return quadrant & 1 == 0 ? quotient(s.0, s.1, c.0, c.1) : -quotient(c.0, c.1, s.0, s.1)
    }

    /// x = n·(π/2) + (r + tail) with r + tail between −π/4 and π/4; returns n modulo 4. π/2 is taken in four pieces,
    /// the first three of 24 bits, so that n times each is exact (the method of Cody and Waite).
    private static func reduce(_ x: Double) -> (Int, Double, Double) {
        if abs(x) <= piOver4 { return (0, x, 0) }
        var x = x
        if abs(x) > 0x1.9p28 { x = x.truncatingRemainder(dividingBy: twoPi) }
        let n = (x * twoOverPi).rounded(.toNearestOrEven)
        let a = x - n * 0x1.921fb4p+0
        let (b, bError) = twoSum(a, -(n * 0x1.4442dp-24))
        let (c, cError) = twoSum(b, -(n * 0x1.846988p-48))
        let (r, tail) = twoSum(c, (bError + cError) - n * 0x1.8cc51701b839ap-72)
        return (Int(n) & 3, r, tail)
    }

    private static func sinKernel(_ r: Double, _ tail: Double) -> Double { sinParts(r, tail).0 }
    private static func cosKernel(_ r: Double, _ tail: Double) -> Double { cosParts(r, tail).0 }

    /// sin(r + tail) for r within π/4 of zero, in two parts: the series to r¹⁹.
    private static func sinParts(_ r: Double, _ tail: Double) -> (Double, Double) {
        let z = r * r
        let q = z * (-1.0 / 6.0 + z * (1.0 / 120.0 + z * (-1.0 / 5040.0 + z * (1.0 / 362880.0 + z * (-1.0 / 39916800.0 + z * (1.0 / 6227020800.0
            + z * (-1.0 / 1307674368000.0 + z * (1.0 / 355687428096000.0 + z * (-1.0 / 121645100408832000.0)))))))))
        return fastTwoSum(r, r * q + tail * (1 - 0.5 * z))
    }

    /// cos(r + tail) for r within π/4 of zero, in two parts: 1 − r²/2 taken exactly, then the series from r⁴ to r¹⁸.
    private static func cosParts(_ r: Double, _ tail: Double) -> (Double, Double) {
        let z = r * r
        let half = 0.5 * z
        let most = 1 - half
        let q = z * z * (1.0 / 24.0 + z * (-1.0 / 720.0 + z * (1.0 / 40320.0 + z * (-1.0 / 3628800.0 + z * (1.0 / 479001600.0
            + z * (-1.0 / 87178291200.0 + z * (1.0 / 20922789888000.0 + z * (-1.0 / 6402373705728000.0))))))))
        return fastTwoSum(most, ((1 - most) - half) + (q - r * tail))
    }

    /// (n + nLo) / (d + dLo), rounded once.
    private static func quotient(_ n: Double, _ nLo: Double, _ d: Double, _ dLo: Double) -> Double {
        let q = n / d
        let (back, backError) = twoProduct(q, d)
        return q + ((((n - back) - backError) + nLo) - q * dLo) / d
    }

    /// The angle whose tangent is x, between −π/2 and π/2.
    package static func atan(_ x: Double) -> Double {
        if x.isNaN { return x }
        let a = abs(x)
        var angle = a > 1 ? atanUnit(1 / a) : atanUnit(a)
        if a > 1 { angle = difference(piOver2, piOver2Lo, angle) }
        return x.sign == .minus ? -angle.0 : angle.0
    }

    /// The angle of the point (x, y), between −π and π: `atan2(y, x)` with the special cases of IEEE 754.
    package static func atan2(_ y: Double, _ x: Double) -> Double {
        if x.isNaN || y.isNaN { return .nan }
        let negative = y.sign == .minus
        func signed(_ angle: Double) -> Double { negative ? -angle : angle }
        if y == 0 { return signed(x.sign == .minus ? pi : 0) }
        if x == 0 { return signed(piOver2) }
        if x.isInfinite {
            if y.isInfinite { return signed(x > 0 ? piOver4 : threePiOver4) }
            return signed(x > 0 ? 0 : pi)
        }
        if y.isInfinite { return signed(piOver2) }
        let ay = abs(y), ax = abs(x)
        // The angle from the nearer axis, then turned to where the point is.
        var angle = ay <= ax ? atanUnit(ay / ax) : atanUnit(ax / ay)
        if ay > ax { angle = difference(piOver2, piOver2Lo, angle) }
        if x < 0 { angle = difference(pi, piLo, angle) }
        return signed(angle.0)
    }

    /// (hi + lo) − angle, all in two parts.
    private static func difference(_ hi: Double, _ lo: Double, _ angle: (Double, Double)) -> (Double, Double) {
        let (sum, error) = twoSum(hi, -angle.0)
        return fastTwoSum(sum, error + (lo - angle.1))
    }

    /// atan(t) for t from 0 to 1, as two parts. t is near k/8; atan(t) = atan(k/8) + atan((t − k/8) / (1 + t·k/8)),
    /// the first from a table and the second, of something below 1/16, from the series to u¹⁵.
    private static func atanUnit(_ t: Double) -> (Double, Double) {
        let k = (t * 8).rounded(.toNearestOrEven)
        var u = t
        if k > 0 {
            let c = k * 0.125
            // 1 + t·c in two parts, so that u is off by the division's own rounding and no more.
            let (product, productError) = twoProduct(t, c)
            let (denominator, sumError) = twoSum(1, product)
            let first = (t - c) / denominator
            u = first - first * ((sumError + productError) / denominator)
        }
        let z = u * u
        let series = u * z * (-1.0 / 3.0 + z * (1.0 / 5.0 + z * (-1.0 / 7.0 + z * (1.0 / 9.0 + z * (-1.0 / 11.0 + z * (1.0 / 13.0 + z * (-1.0 / 15.0)))))))
        let (hi, lo) = atanOfEighths[Int(k)]
        if k == 0 { return fastTwoSum(u, series) }
        let (sum, error) = twoSum(hi, u)
        return fastTwoSum(sum, error + (lo + series))
    }

    // MARK: - Hyperbolic

    /// The hyperbolic tangent.
    package static func tanh(_ x: Double) -> Double {
        if x.isNaN { return x }
        let a = abs(x)
        if a < 0x1p-28 { return x }
        let magnitude: Double
        if a < 0.5 {
            // sinh over cosh, each from its series.
            let z = a * a
            let sinh = fastTwoSum(a, a * z * (1.0 / 6.0 + z * (1.0 / 120.0 + z * (1.0 / 5040.0 + z * (1.0 / 362880.0 + z * (1.0 / 39916800.0
                + z * (1.0 / 6227020800.0 + z * (1.0 / 1307674368000.0 + z * (1.0 / 355687428096000.0)))))))))
            let cosh = fastTwoSum(1, z * (1.0 / 2.0 + z * (1.0 / 24.0 + z * (1.0 / 720.0 + z * (1.0 / 40320.0 + z * (1.0 / 3628800.0
                + z * (1.0 / 479001600.0 + z * (1.0 / 87178291200.0 + z * (1.0 / 20922789888000.0)))))))))
            magnitude = quotient(sinh.0, sinh.1, cosh.0, cosh.1)
        } else if a < 20 {
            let e = exp(-2 * a, plus: 0)
            let above = fastTwoSum(1, -e), below = fastTwoSum(1, e)
            magnitude = quotient(above.0, above.1, below.0, below.1)
        } else {
            magnitude = 1
        }
        return x < 0 ? -magnitude : magnitude
    }

    // MARK: - Single precision

    package static func exp(_ x: Float) -> Float { Float(exp(Double(x))) }
    package static func log(_ x: Float) -> Float { Float(log(Double(x))) }
    package static func log10(_ x: Float) -> Float { Float(log10(Double(x))) }
    package static func pow(_ x: Float, _ y: Float) -> Float { Float(pow(Double(x), Double(y))) }
    package static func cbrt(_ x: Float) -> Float { Float(cbrt(Double(x))) }
    package static func hypot(_ x: Float, _ y: Float) -> Float { Float(hypot(Double(x), Double(y))) }
    package static func sin(_ x: Float) -> Float { Float(sin(Double(x))) }
    package static func cos(_ x: Float) -> Float { Float(cos(Double(x))) }
    package static func tan(_ x: Float) -> Float { Float(tan(Double(x))) }
    package static func atan(_ x: Float) -> Float { Float(atan(Double(x))) }
    package static func atan2(_ y: Float, _ x: Float) -> Float { Float(atan2(Double(y), Double(x))) }
    package static func tanh(_ x: Float) -> Float { Float(tanh(Double(x))) }

    // MARK: - Exact sums and products

    /// a + b as a Double and the part the Double could not hold.
    @inline(__always) private static func twoSum(_ a: Double, _ b: Double) -> (Double, Double) {
        let sum = a + b
        let bPart = sum - a
        return (sum, (a - (sum - bPart)) + (b - bPart))
    }
    /// The same, when a is the larger in magnitude.
    @inline(__always) private static func fastTwoSum(_ a: Double, _ b: Double) -> (Double, Double) {
        let sum = a + b
        return (sum, b - (sum - a))
    }
    /// a · b as a Double and the part the Double could not hold (Dekker's product: each factor split in two halves of
    /// 26 bits, so every partial product is exact). No fused multiply-add: that would not be the same everywhere.
    @inline(__always) private static func twoProduct(_ a: Double, _ b: Double) -> (Double, Double) {
        let splitter = 134217729.0
        let aScaled = splitter * a, bScaled = splitter * b
        let aHi = aScaled - (aScaled - a), bHi = bScaled - (bScaled - b)
        let aLo = a - aHi, bLo = b - bHi
        let product = a * b
        return (product, ((aHi * bHi - product) + aHi * bLo + aLo * bHi) + aLo * bLo)
    }

    // MARK: - Constants (each the Double nearest the true value, or the true value in two parts)

    package static let pi = 0x1.921fb54442d18p+1
    private static let piLo = 0x1.1a62633145c07p-53
    private static let piOver2 = 0x1.921fb54442d18p+0
    private static let piOver2Lo = 0x1.1a62633145c07p-54
    private static let piOver4 = 0x1.921fb54442d18p-1
    private static let threePiOver4 = 0x1.2d97c7f3321d2p+1
    private static let twoPi = 0x1.921fb54442d18p+2
    private static let twoOverPi = 0x1.45f306dc9c883p-1
    /// ln 2: the first 42 bits, so that a whole number of them is exact, and the rest.
    private static let ln2Hi = 0x1.62e42fefa38p-1
    private static let ln2Lo = 0x1.ef35793c7673p-45
    /// ln 2 / 32: the first 36 bits and the rest.
    private static let ln2Over32Hi = 0x1.62e42fefap-6
    private static let ln2Over32Lo = 0x1.cf79abc9e3b3ap-45
    private static let thirtyTwoOverLn2 = 0x1.71547652b82fep+5
    private static let oneOverLn10Hi = 0x1.bcb7b1526e50ep-2
    private static let oneOverLn10Lo = 0x1.95355baaafad3p-57

    /// 2^(j/32) for j from 0 to 31, each in two parts.
    private static let twoToTheThirtySeconds: [(Double, Double)] = [
        (1, 0), (0x1.059b0d3158574p+0, 0x1.d73e2a475b465p-55),
        (0x1.0b5586cf9890fp+0, 0x1.8a62e4adc610bp-54), (0x1.11301d0125b51p+0, -0x1.6c51039449b3ap-54),
        (0x1.172b83c7d517bp+0, -0x1.19041b9d78a76p-55), (0x1.1d4873168b9aap+0, 0x1.e016e00a2643cp-54),
        (0x1.2387a6e756238p+0, 0x1.9b07eb6c70573p-54), (0x1.29e9df51fdee1p+0, 0x1.612e8afad1255p-55),
        (0x1.306fe0a31b715p+0, 0x1.6f46ad23182e4p-55), (0x1.371a7373aa9cbp+0, -0x1.63aeabf42eae2p-54),
        (0x1.3dea64c123422p+0, 0x1.ada0911f09ebcp-55), (0x1.44e086061892dp+0, 0x1.89b7a04ef80dp-59),
        (0x1.4bfdad5362a27p+0, 0x1.d4397afec42e2p-56), (0x1.5342b569d4f82p+0, -0x1.07abe1db13cadp-55),
        (0x1.5ab07dd485429p+0, 0x1.6324c054647adp-54), (0x1.6247eb03a5585p+0, -0x1.383c17e40b497p-54),
        (0x1.6a09e667f3bcdp+0, -0x1.bdd3413b26456p-54), (0x1.71f75e8ec5f74p+0, -0x1.16e4786887a99p-55),
        (0x1.7a11473eb0187p+0, -0x1.41577ee04992fp-55), (0x1.82589994cce13p+0, -0x1.d4c1dd41532d8p-54),
        (0x1.8ace5422aa0dbp+0, 0x1.6e9f156864b27p-54), (0x1.93737b0cdc5e5p+0, -0x1.75fc781b57ebcp-57),
        (0x1.9c49182a3f09p+0, 0x1.c7c46b071f2bep-56), (0x1.a5503b23e255dp+0, -0x1.d2f6edb8d41e1p-54),
        (0x1.ae89f995ad3adp+0, 0x1.7a1cd345dcc81p-54), (0x1.b7f76f2fb5e47p+0, -0x1.5584f7e54ac3bp-56),
        (0x1.c199bdd85529cp+0, 0x1.11065895048ddp-55), (0x1.cb720dcef9069p+0, 0x1.503cbd1e949dbp-56),
        (0x1.d5818dcfba487p+0, 0x1.2ed02d75b3707p-55), (0x1.dfc97337b9b5fp+0, -0x1.1a5cd4f184b5cp-54),
        (0x1.ea4afa2a490dap+0, -0x1.e9c23179c2893p-54), (0x1.f50765b6e454p+0, 0x1.9d3e12dd8a18bp-54),
    ]

    /// atan(k/8) for k from 0 to 8, each in two parts.
    private static let atanOfEighths: [(Double, Double)] = [
        (0, 0), (0x1.fd5ba9aac2f6ep-4, -0x1.cd37686760c17p-59), (0x1.f5b75f92c80ddp-3, 0x1.8ab6e3cf7afbdp-57),
        (0x1.6f61941e4def1p-2, -0x1.c63aae6f6e918p-56), (0x1.dac670561bb4fp-2, 0x1.a2b7f222f65e2p-56),
        (0x1.1e00babdefeb4p-1, -0x1.928df287a668fp-58), (0x1.4978fa3269ee1p-1, 0x1.2419a87f2a458p-56),
        (0x1.700a7c5784634p-1, -0x1.8c34d25aadef6p-56), (0x1.921fb54442d18p-1, 0x1.1a62633145c07p-55),
    ]
}
