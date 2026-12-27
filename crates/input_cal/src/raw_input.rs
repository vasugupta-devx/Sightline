//! High-priority raw mouse-input accumulator.
//!
//! The OS delivers mouse samples at the polling rate of the device (1000 Hz – 8000 Hz) while the
//! renderer runs at 240–360 FPS. This accumulator buffers every raw sample with its own
//! microsecond timestamp and lets the render thread drain the sum once per frame, so high-rate
//! mice neither lose counts nor couple the simulation to the render rate. It is lock-free from the
//! caller's point of view: on the bridge side `push` is called from the input callback and `drain`
//! from the frame loop.
//!
//! The math is pure integer-free `f64` accumulation in *counts*; OS pointer acceleration, pointer
//! speed and in-game sensitivity are never applied here.

/// Result of draining the accumulator for one render frame.
#[derive(Debug, Clone, Copy, Default, PartialEq)]
pub struct RawDelta {
    /// Accumulated horizontal counts (right = positive).
    pub dx: f64,
    /// Accumulated vertical counts (up = positive, matching [`crate::raw_input`] callers' convention).
    pub dy: f64,
    /// Number of samples folded into this delta.
    pub samples: u32,
    /// Timestamp of the newest sample (µs, same clock as pushed timestamps).
    pub last_ts_us: u64,
    /// Time between the newest sample of this frame and the newest sample of the previous frame
    /// (µs). Zero on the first drain.
    pub frame_span_us: u64,
    /// Timing span between the first and last sample inside this frame (µs).
    pub sample_span_us: u64,
    /// Estimated polling rate in Hz (`samples / span`), 0 when it cannot be estimated.
    pub hz_estimate: f64,
    /// Samples dropped because their timestamp went backwards.
    pub dropped: u32,
}

/// Accumulates raw mouse counts between drains.
#[derive(Debug, Default, Clone)]
pub struct RawInputAccumulator {
    dx: f64,
    dy: f64,
    samples: u32,
    dropped: u32,
    first_ts_us: Option<u64>,
    last_ts_us: Option<u64>,
    last_drained_ts_us: Option<u64>,
    max_pending: u32,
}

impl RawInputAccumulator {
    /// Create an empty accumulator. `max_pending` caps the number of samples buffered between
    /// two drains (e.g. 8192, i.e. one full second at 8 kHz); further samples are dropped and
    /// counted in [`RawDelta::dropped`] so a stalled render thread cannot grow memory without bound.
    pub fn new(max_pending: u32) -> Self {
        Self { max_pending: max_pending.max(1), ..Default::default() }
    }

    /// Push one raw sample. `timestamp_us` must be monotonic (any monotonic clock in µs); samples
    /// whose timestamp is older than the previous sample are dropped.
    ///
    /// Returns `true` if the sample was accepted.
    pub fn push(&mut self, dx: f64, dy: f64, timestamp_us: u64) -> bool {
        if let Some(last) = self.last_ts_us {
            if timestamp_us < last {
                self.dropped = self.dropped.saturating_add(1);
                return false;
            }
        }
        if self.samples >= self.max_pending {
            self.dropped = self.dropped.saturating_add(1);
            return false;
        }
        if self.first_ts_us.is_none() {
            self.first_ts_us = Some(timestamp_us);
        }
        self.last_ts_us = Some(timestamp_us);
        self.dx += dx;
        self.dy += dy;
        self.samples += 1;
        true
    }

    /// Number of samples currently buffered.
    pub fn pending_samples(&self) -> u32 {
        self.samples
    }

    /// Drain everything pushed since the previous drain. `now_us` is the caller's current
    /// microsecond timestamp and only informs the next frame's span when no sample arrives.
    pub fn drain(&mut self, now_us: u64) -> RawDelta {
        let sample_span_us = match (self.first_ts_us, self.last_ts_us) {
            (Some(a), Some(b)) => b.saturating_sub(a),
            _ => 0,
        };
        let last_ts = self.last_ts_us.unwrap_or(now_us);
        let frame_span_us = match self.last_drained_ts_us {
            Some(prev) => last_ts.saturating_sub(prev),
            None => 0,
        };
        let hz_estimate = if self.samples >= 2 && sample_span_us > 0 {
            // samples-1 intervals span sample_span_us microseconds.
            (self.samples as f64 - 1.0) / (sample_span_us as f64 * 1e-6)
        } else if self.samples >= 2 && frame_span_us > 0 {
            self.samples as f64 / (frame_span_us as f64 * 1e-6)
        } else {
            0.0
        };
        let out = RawDelta {
            dx: self.dx,
            dy: self.dy,
            samples: self.samples,
            last_ts_us: last_ts,
            frame_span_us,
            sample_span_us,
            hz_estimate,
            dropped: self.dropped,
        };
        self.dx = 0.0;
        self.dy = 0.0;
        self.samples = 0;
        self.dropped = 0;
        self.first_ts_us = None;
        if out.samples > 0 {
            self.last_drained_ts_us = Some(last_ts);
        }
        out
    }

    /// Forget all buffered samples and timing history (used when a drill restarts).
    pub fn reset(&mut self) {
        *self = Self::new(self.max_pending);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn eight_khz_mouse_in_a_240_fps_frame() {
        let mut acc = RawInputAccumulator::new(8192);
        // 8000 Hz → one sample every 125 µs. A 240 FPS frame is 4167 µs → 33 samples.
        let mut ts = 1_000_000u64;
        let mut pushed_dx = 0.0;
        for i in 0..33 {
            let dx = if i % 2 == 0 { 3.0 } else { -1.0 };
            pushed_dx += dx;
            assert!(acc.push(dx, 2.0, ts));
            ts += 125;
        }
        let d = acc.drain(ts);
        assert_eq!(d.samples, 33);
        assert!((d.dx - pushed_dx).abs() < 1e-12);
        assert!((d.dy - 66.0).abs() < 1e-12);
        assert_eq!(d.sample_span_us, 32 * 125);
        // (33 - 1) / 0.004 s = 8000 Hz
        assert!((d.hz_estimate - 8000.0).abs() < 1e-6, "{}", d.hz_estimate);
        assert_eq!(d.dropped, 0);
        assert_eq!(acc.pending_samples(), 0);
    }

    #[test]
    fn decoupled_from_frame_rate_and_no_count_loss() {
        for frame_us in [8333u64, 4167, 2778, 16667] {
            let mut acc = RawInputAccumulator::new(65536);
            let (mut ts, mut total_in, mut total_out) = (0u64, 0.0f64, 0.0f64);
            let start = ts;
            // 250 ms of 8000 Hz input, drained at an arbitrary frame period.
            while ts - start < 250_000 {
                let next_frame = ts + frame_us;
                while ts < next_frame {
                    acc.push(1.25, -0.5, ts);
                    total_in += 1.25;
                    ts += 125;
                }
                let d = acc.drain(ts);
                total_out += d.dx;
            }
            assert!((total_in - total_out).abs() < 1e-9, "frame {frame_us}: {total_in} vs {total_out}");
        }
    }

    #[test]
    fn frame_span_and_out_of_order_samples() {
        let mut acc = RawInputAccumulator::new(64);
        acc.push(1.0, 0.0, 1000);
        acc.push(1.0, 0.0, 1125);
        let d1 = acc.drain(1200);
        assert_eq!(d1.frame_span_us, 0);
        acc.push(5.0, 5.0, 2000);
        acc.push(9.0, 9.0, 1500); // backwards → dropped
        assert!(!acc.push(0.0, 0.0, 1400));
        let d2 = acc.drain(2100);
        assert_eq!(d2.samples, 1);
        assert_eq!(d2.dx, 5.0);
        assert_eq!(d2.dropped, 2);
        assert_eq!(d2.frame_span_us, 875); // newest sample 2000 - newest sample of the previous frame (1125)
        assert_eq!(d2.hz_estimate, 0.0); // only one sample in this frame
    }

    #[test]
    fn pending_cap_and_reset() {
        let mut acc = RawInputAccumulator::new(4);
        for i in 0..10 {
            acc.push(1.0, 1.0, i * 125);
        }
        let d = acc.drain(2000);
        assert_eq!(d.samples, 4);
        assert_eq!(d.dropped, 6);
        acc.push(2.0, 2.0, 3000);
        acc.reset();
        assert_eq!(acc.pending_samples(), 0);
        let d = acc.drain(4000);
        assert_eq!(d.samples, 0);
        assert_eq!(d.frame_span_us, 0);
    }
}
