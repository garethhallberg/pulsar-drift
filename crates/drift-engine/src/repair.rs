//! Render edits from immutable stereo source audio off the device thread.
use crate::{Frame, RATE};

#[derive(Clone, Copy, Debug)]
#[repr(C)]
pub struct Edit {
    pub start: u32,
    pub end: u32,
    pub fade: u32,
    pub donor: u32, // u32::MAX selects a gain envelope
    pub db: f32,
}

impl Edit {
    fn valid(self, frames: usize) -> bool {
        let len = self.end.saturating_sub(self.start);
        len >= 8
            && self.end as usize <= frames
            && self.fade > 0
            && self.fade <= len / 2
            && (-60.0..=0.).contains(&self.db)
            && (self.donor == u32::MAX
                || (self.donor as usize + len as usize <= frames
                    && (self.donor >= self.end
                        || self.donor as usize + len as usize <= self.start as usize)))
    }
}

// Double precision keeps a narrow mains notch accurate at 48 kHz.
fn filter(audio: &mut [Frame], hz: f64, notch: bool) {
    let w = std::f64::consts::TAU * hz / RATE as f64;
    let c = w.cos();
    let alpha = w.sin() / if notch { 60. } else { std::f64::consts::SQRT_2 };
    let norm = 1. / (1. + alpha);
    let b = if notch { 1. } else { (1. + c) * 0.5 } * norm;
    let a1 = -2. * c * norm;
    let a2 = (1. - alpha) * norm;
    let b1 = if notch { a1 } else { -2. * b };
    let mut state = [[0.; 2]; 2];
    for frame in audio {
        for (x, z) in frame.iter_mut().zip(&mut state) {
            let input = *x as f64;
            let y = input * b + z[0];
            z[0] = input * b1 - y * a1 + z[1];
            z[1] = input * b - y * a2;
            *x = y as f32;
        }
    }
}

pub fn render(src: &[Frame], out: &mut [Frame], edits: &[Edit], highpass: f32, notch: f32) -> bool {
    if src.len() != out.len()
        || edits.iter().any(|e| !e.valid(src.len()))
        || !(highpass == 0. || (20.0..=300.).contains(&highpass))
        || !(notch == 0. || (40.0..=400.).contains(&notch))
    {
        return false;
    }
    out.copy_from_slice(src);
    for e in edits {
        let len = (e.end - e.start) as usize;
        let gain = pulsar_dsp::fx::db_to_gain(e.db);
        for (i, frame) in out[e.start as usize..e.end as usize].iter_mut().enumerate() {
            let t = (i.min(len - 1 - i) as f32 / e.fade as f32).min(1.);
            let blend = t * t * (3. - 2. * t);
            for (ch, x) in frame.iter_mut().enumerate() {
                let replacement = if e.donor == u32::MAX {
                    *x * gain
                } else {
                    src[e.donor as usize + i][ch]
                };
                *x += blend * (replacement - *x);
            }
        }
    }
    if highpass > 0. {
        filter(out, highpass as f64, false);
    }
    if notch > 0. {
        filter(out, notch as f64, true);
    }
    out.iter().flatten().all(|s| s.is_finite())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn stereo_patch_and_envelope() {
        let mut src = [[1., -1.]; 64];
        src[32..].fill([0.3, 0.6]);
        let mut out = src;
        let mut e = Edit {
            start: 4,
            end: 24,
            fade: 4,
            donor: 32,
            db: -20.,
        };
        assert!(render(&src, &mut out, &[e], 0., 0.));
        assert_eq!(out[4], src[4]);
        assert_eq!(out[23], src[23]);
        assert_eq!(out[9], src[37]);
        assert!((out[6][0] - 0.65).abs() < 1e-6);
        e.donor = 16;
        assert!(!render(&src, &mut out, &[e], 0., 0.));
        e.donor = u32::MAX;
        assert!(render(&src, &mut out, &[e], 0., 0.));
        assert!((out[12][0] - 0.1).abs() < 1e-6);
        assert_eq!(out[24..], src[24..]);
    }
    #[test]
    fn suppresses_rumble_and_mains_preserving_other_channel() {
        for (freq, hp, notch) in [(50., 0., 50.), (60., 0., 60.), (10., 100., 0.)] {
            let src: Vec<_> = (0..RATE * 2)
                .map(|i| {
                    let t = i as f64 * std::f64::consts::TAU / RATE as f64;
                    [(t * freq).sin() as f32, (t * 1000.).sin() as f32]
                })
                .collect();
            let mut out = src.clone();
            assert!(render(&src, &mut out, &[], hp, notch));
            let rms = |c: usize| {
                (out[RATE..].iter().map(|x| x[c] * x[c]).sum::<f32>() / RATE as f32).sqrt()
            };
            assert!(rms(0) < 0.01 && (0.70..0.71).contains(&rms(1)));
        }
    }
}
