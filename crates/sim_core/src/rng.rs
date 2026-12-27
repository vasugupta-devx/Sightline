//! Small deterministic PRNG (xorshift64*) used for target placement, returns and recoil patterns.
//!
//! Identical seeds produce identical sequences on every platform — no `rand` dependency, no
//! floating-point platform drift beyond IEEE-754 basic ops.

/// Deterministic xorshift64* generator.
#[derive(Debug, Clone)]
pub struct Rng {
    state: u64,
}

impl Rng {
    /// Seed the generator. Zero is remapped to a fixed non-zero constant.
    pub fn new(seed: u64) -> Self {
        let s = if seed == 0 { 0x9E37_79B9_7F4A_7C15 } else { seed };
        Self { state: s ^ 0x2545_F491_4F6C_DD1D }
    }

    /// Next raw 64-bit value.
    #[inline]
    pub fn next_u64(&mut self) -> u64 {
        let mut x = self.state;
        x ^= x >> 12;
        x ^= x << 25;
        x ^= x >> 27;
        self.state = x;
        x.wrapping_mul(0x2545_F491_4F6C_DD1D)
    }

    /// Uniform float in `[0, 1)` (53-bit resolution).
    #[inline]
    pub fn next_f32(&mut self) -> f32 {
        ((self.next_u64() >> 11) as f64 / (1u64 << 53) as f64) as f32
    }

    /// Uniform float in `[lo, hi)`.
    #[inline]
    pub fn range(&mut self, lo: f32, hi: f32) -> f32 {
        lo + (hi - lo) * self.next_f32()
    }

    /// Uniform integer in `[0, n)` (returns 0 for `n == 0`).
    #[inline]
    pub fn below(&mut self, n: u32) -> u32 {
        if n == 0 {
            0
        } else {
            (self.next_u64() % n as u64) as u32
        }
    }

    /// FNV-1a hash of an arbitrary string, handy for seeding from drill ids.
    pub fn hash_str(s: &str, salt: u64) -> u64 {
        let mut h: u64 = 0xcbf2_9ce4_8422_2325 ^ salt;
        for b in s.as_bytes() {
            h ^= *b as u64;
            h = h.wrapping_mul(0x0000_0100_0000_01B3);
        }
        h
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn deterministic_same_seed() {
        let (mut a, mut b) = (Rng::new(42), Rng::new(42));
        for _ in 0..1000 {
            assert_eq!(a.next_u64(), b.next_u64());
        }
        let mut c = Rng::new(43);
        assert_ne!(Rng::new(42).next_u64(), c.next_u64());
    }

    #[test]
    fn ranges_and_distribution_are_sane() {
        let mut r = Rng::new(7);
        let (mut sum, mut n) = (0.0f64, 0);
        for _ in 0..10_000 {
            let v = r.range(-2.0, 6.0);
            assert!((-2.0..6.0).contains(&v), "{v}");
            sum += v as f64;
            n += 1;
        }
        let mean = sum / n as f64;
        assert!((mean - 2.0).abs() < 0.15, "mean {mean}");
        for _ in 0..100 {
            assert!(r.below(5) < 5);
        }
    }

    #[test]
    fn string_hash_is_stable() {
        assert_eq!(Rng::hash_str("21_long_range_tap_reset", 1), Rng::hash_str("21_long_range_tap_reset", 1));
        assert_ne!(Rng::hash_str("a", 1), Rng::hash_str("b", 1));
    }
}
