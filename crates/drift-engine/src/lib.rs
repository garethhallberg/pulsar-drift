pub mod extend;
pub mod repair;
use pulsar_dsp::smooth::Smoothed;

pub const RATE: usize = 48000;
pub const LANES: usize = 8;
pub type Frame = [f32; 2];

// Source coordinates are half-open stereo frame ranges. Fades follow playback
// direction, so reversing never changes the stored endpoints.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
#[repr(C)]
pub struct Region {
    pub start: u32,
    pub end: u32,
    pub fade_in: u32,
    pub fade_out: u32,
    pub reverse: u32,
    pub crossfade: u32,
}
impl Region {
    pub fn valid(self, frames: usize) -> bool {
        if self.end == 0 {
            return self == Self::default();
        }
        let n = self.end.saturating_sub(self.start);
        n >= 8
            && self.end as usize <= frames
            && self.fade_in <= n
            && self.fade_out <= n
            && self.reverse <= 1
            && self.crossfade <= RATE as u32
    }
}

#[derive(Clone, Copy)]
#[repr(C)]
pub struct Params {
    pub gain: f32,
    pub pan: f32,
    pub speed: f32,
    pub distance: f32,
    pub min_wait: f32,
    pub max_wait: f32,
    pub wind: f32,
    pub mode: u32,
    pub mute: u32,
    pub solo: u32,
    pub seed: u32,
    pub region: Region,
}
impl Default for Params {
    fn default() -> Self {
        Self {
            gain: 1.,
            pan: 0.,
            speed: 1.,
            distance: 0.,
            min_wait: 5.,
            max_wait: 15.,
            wind: 0.,
            mode: 0,
            mute: 0,
            solo: 0,
            seed: 1,
            region: Region::default(),
        }
    }
}
impl Params {
    pub fn valid(&self) -> bool {
        (0.0..=2.).contains(&self.gain)
            && (-1.0..=1.).contains(&self.pan)
            && (0.25..=2.).contains(&self.speed)
            && (0.0..=1.).contains(&self.distance)
            && (0.0..=600.).contains(&self.min_wait)
            && (self.min_wait..=600.).contains(&self.max_wait)
            && (-1.0..=1.).contains(&self.wind)
            && self.mode <= 2
    }
}
fn random(seed: &mut u32) -> f32 {
    *seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
    (*seed >> 8) as f32 / 16777216.
}
pub struct Lane {
    pub audio: Vec<Frame>,
    pub original: Vec<Frame>,
    blend: [Smoothed; 2],
    weights: Frame,
    pub params: Params,
    pub pos: f64,
    pub wait: usize,
    pub peak: f32,
    seed: u32,
    variation: f32,
    offset: f32,
    filter: f32,
    last: Frame,
    gain: [Smoothed; 2],
}
impl Default for Lane {
    fn default() -> Self {
        let mut smooth = Smoothed::new(0.);
        smooth.prepare(RATE as f32, 0.006);
        Self {
            audio: vec![],
            original: vec![],
            blend: [smooth; 2],
            weights: [1., 0.],
            params: Params::default(),
            pos: 0.,
            wait: 0,
            peak: 0.,
            seed: 1,
            variation: 1.,
            offset: 0.,
            filter: 1.,
            last: [0.; 2],
            gain: [smooth; 2],
        }
    }
}
impl Lane {
    fn compare(&mut self, weights: Frame) {
        for (g, w) in self.blend.iter_mut().zip(weights) {
            g.set(w);
        }
    }
    pub fn rewind(&mut self) {
        self.weights = [1., 0.];
        for (g, w) in self.blend.iter_mut().zip(self.weights) {
            g.reset(w);
        }
        self.pos = 0.;
        self.wait = 0;
        self.seed = self.params.seed;
        self.variation = 1.;
        self.offset = 0.;
        self.last = [0.; 2];
        for g in &mut self.gain {
            g.reset(0.)
        }
    }
    fn prepare(&mut self, solo: bool, wind: f32) {
        let p = self.params;
        let volume = if p.mute != 0 || (solo && p.solo == 0) {
            0.
        } else {
            p.gain * (1. + (wind - 0.5) * p.wind) * 10f32.powf(-0.8 * p.distance)
        };
        self.filter = 1. - (-2.62 * 0.05f32.powf(p.distance)).exp();
        self.gain[0].set(volume * (1. - p.pan.max(0.)));
        self.gain[1].set(volume * (1. + p.pan.min(0.)));
    }
    fn length(&self) -> usize {
        let r = self.params.region;
        if r.end == 0 {
            self.audio.len()
        } else {
            (r.end - r.start) as usize
        }
    }
    fn sample(&self, t: f64, c: usize) -> f32 {
        let r = self.params.region;
        let n = self.length();
        let at = |i: usize| {
            let source = if r.reverse != 0 { n - 1 - i } else { i };
            let index = r.start as usize + source;
            let wet = self.audio[index][c];
            if self.original.is_empty() {
                wet
            } else {
                wet * self.weights[0] + self.original[index][c] * self.weights[1]
            }
        };
        let i = t as usize;
        let x = at(i);
        let mut y = x + (t - i as f64) as f32 * (at((i + 1).min(n - 1)) - x);
        if r.fade_in > 0 {
            y *= (t as f32 / r.fade_in as f32).min(1.);
        }
        if r.fade_out > 0 {
            y *= (((n - 1) as f64 - t) as f32 / r.fade_out as f32).clamp(0., 1.);
        }
        y
    }
    fn overlap(&self) -> usize {
        let frames = if self.params.region.end == 0 {
            2400
        } else {
            self.params.region.crossfade as usize
        };
        frames.min(self.length() / 4)
    }
    fn joined(&self, t: f64, c: usize, fade: usize) -> f32 {
        let mut x = self.sample(t, c);
        if fade != 0 {
            let tail = t - (self.length() - fade) as f64;
            if tail >= 0. {
                x += (self.sample(tail, c) - x) * (tail / fade as f64) as f32;
            }
        }
        x
    }
    // A sample export is pre-fader. A baked loop begins after the overlap,
    // where the live renderer resumes on every subsequent pass.
    pub fn single_pass(&self, frame: usize, bake: bool) -> Frame {
        let fade = if bake { self.overlap() } else { 0 };
        let t = frame as f64 * self.params.speed as f64 + fade as f64;
        if t >= self.length() as f64 {
            return [0.; 2];
        }
        [self.joined(t, 0, fade), self.joined(t, 1, fade)]
    }
    fn mix(&mut self, out: &mut Frame) {
        if self.audio.is_empty() || self.wait == usize::MAX {
            return;
        }
        if self.wait > 0 {
            self.wait -= 1;
            return;
        }
        if !self.original.is_empty() {
            self.weights = [self.blend[0].tick(), self.blend[1].tick()];
        }
        let n = self.length() as f64;
        let fade = self.overlap();
        let p = self.params;
        for (c, sum) in out.iter_mut().enumerate() {
            let mut x = self.joined(self.pos, c, if p.mode == 0 { fade } else { 0 });
            if p.mode != 0 {
                x *= (self.pos.min(n - self.pos) / 240.).min(1.) as f32;
            }
            self.last[c] += self.filter * (x - self.last[c]);
            let side = if c == 0 { -self.offset } else { self.offset };
            let value = self.last[c] * self.gain[c].tick() * self.variation * (1. + side);
            self.peak = self.peak.max(value.abs());
            *sum += value;
        }
        self.pos += p.speed as f64;
        if self.pos >= n {
            self.pos -= n;
            match p.mode {
                0 => self.pos += fade as f64,
                1 => {
                    self.wait = ((p.min_wait + random(&mut self.seed) * (p.max_wait - p.min_wait))
                        * RATE as f32)
                        .round() as usize;
                    self.variation = 0.75 + 0.25 * random(&mut self.seed);
                    self.offset = 0.25 * (random(&mut self.seed) - 0.5);
                }
                _ => self.wait = usize::MAX,
            }
        }
    }
}
pub struct Mixer {
    pub lanes: [Lane; LANES],
    pub wind: f32,
    preview: Option<(usize, Params)>,
}
impl Default for Mixer {
    fn default() -> Self {
        Self {
            lanes: Default::default(),
            wind: 0.5,
            preview: None,
        }
    }
}
impl Mixer {
    pub fn compare(&mut self, weights: Frame) {
        if let Some((i, _)) = self.preview {
            self.lanes[i].compare(weights);
        }
    }
    pub fn stop_preview(&mut self) {
        if let Some((id, saved)) = self.preview.take() {
            self.lanes[id].params = saved;
            self.lanes[id].rewind();
        }
    }
    pub fn preview(&mut self, id: usize, region: Region) {
        self.stop_preview();
        let lane = &mut self.lanes[id];
        if !region.valid(lane.audio.len()) {
            return;
        }
        self.preview = Some((id, lane.params));
        lane.params.region = region;
        lane.params.mode = 0;
        lane.params.solo = 1;
        lane.params.mute = 0;
        lane.rewind();
    }
    pub fn prepare(&mut self) {
        let solo = self
            .lanes
            .iter()
            .any(|l| !l.audio.is_empty() && l.params.solo != 0);
        for l in &mut self.lanes {
            l.prepare(solo, self.wind)
        }
    }
    pub fn tick(&mut self) -> Frame {
        let mut out = [0.; 2];
        if let Some((id, _)) = self.preview {
            self.lanes[id].mix(&mut out);
            return out;
        }
        for l in &mut self.lanes {
            l.mix(&mut out)
        }
        out
    }
}

// A small deterministic listening scene. No samples or model downloads.
pub fn demo(index: usize, out: &mut [Frame]) {
    let mut seed = index as u32 + 1;
    let mut low = [0.; 2];
    let mut high = [0.; 2];
    let sine = |x: f32| (x * std::f32::consts::TAU).sin();
    let duration = out.len() as f32 / RATE as f32;
    for (i, frame) in out.iter_mut().enumerate() {
        let t = i as f32 / RATE as f32;
        for c in 0..2 {
            let noise = random(&mut seed) * 2. - 1.;
            high[c] += 0.24 * (noise - high[c]);
            low[c] += 0.023 * (noise - low[c]);
            let phase = 0.03 * c as f32;
            frame[c] = match index {
                0 => {
                    (high[c] - low[c])
                        * (0.32 + 0.14 * sine(t * 0.27 + phase) + 0.11 * sine(t * 0.51))
                        + low[c] * 0.65
                }
                1 => {
                    // Let the firing rhythm carry into the midrange on small speakers.
                    let rev = 46. * t + 0.13 * sine(0.32 * t);
                    let pulse = 0.74 + 0.26 * sine(rev / 6.);
                    0.095
                        * (sine(rev)
                            + 0.65 * sine(2. * rev + phase)
                            + pulse
                                * (0.65 * sine(4. * rev)
                                    + 0.5 * sine(5. * rev + 0.2)
                                    + 0.32 * sine(7. * rev)
                                    + 0.19 * sine(11. * rev)))
                }
                2 => {
                    let gust = 0.5 + 0.5 * sine(0.16 * t + 0.13 * sine(0.41 * t));
                    let wire = 526. * t + 5. * sine(0.4 * t) + phase;
                    low[c] * (0.44 + 0.58 * gust)
                        + gust * (0.075 * sine(wire) + 0.025 * sine(wire * 1.52 + phase))
                }
                _ => {
                    let breath = 0.05 * sine(0.83 * t);
                    0.18 * (sine(109. * t + breath)
                        + 0.78 * sine(164. * t + phase)
                        + 0.52 * sine(218.3 * t + breath)
                        + 0.38 * sine(328. * t + phase)
                        + 0.21 * sine(491.8 * t))
                        * (t * 4.).min(1.)
                        * (-(t - duration * 0.42).max(0.) * 1.8).exp()
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn baked_cycle_uses_same_overlap_as_live_loop() {
        let mut m = Mixer::default();
        let l = &mut m.lanes[0];
        l.audio = (0..64).map(|i| [i as f32, -1.]).collect();
        l.params.region = Region {
            start: 8,
            end: 40,
            crossfade: 4,
            ..Region::default()
        };
        assert_eq!(l.single_pass(0, false), [8., -1.]);
        assert_eq!(l.single_pass(0, true), [12., -1.]);
        assert_eq!(l.single_pass(26, true), [24., -1.]);
        assert_eq!(l.single_pass(28, true), [0., 0.]);
        m.prepare();
        for _ in 0..32 {
            m.tick();
        }
        assert_eq!(m.lanes[0].pos, 4.);
        assert!(m.lanes[0].peak > 0.);
    }
    #[test]
    fn region_and_preview() {
        let mut m = Mixer::default();
        let l = &mut m.lanes[1];
        l.audio = (0..64).map(|i| [i as f32, -(i as f32)]).collect();
        let mut r = Region {
            start: 8,
            end: 24,
            reverse: 1,
            ..Default::default()
        };
        assert!(r.valid(64));
        assert!(!r.valid(23));
        l.params.region = r;
        assert_eq!(l.sample(0., 0), 23.);
        assert_eq!(l.sample(1.5, 1), -21.5);
        assert_eq!(l.sample(15., 0), 8.);
        r.fade_in = 4;
        r.fade_out = 4;
        l.params.region = r;
        assert_eq!(l.sample(0., 0), 0.);
        assert_eq!(l.sample(2., 0), 10.5);
        assert_eq!(l.sample(15., 0), 0.);
        l.params.mute = 1;
        l.params.mode = 2;
        m.lanes[0].audio = vec![[1., 1.]; 128];
        m.lanes[0].params.solo = 1;
        m.preview(
            1,
            Region {
                start: 10,
                end: 18,
                ..Default::default()
            },
        );
        m.prepare();
        for _ in 0..128 {
            let x = m.tick();
            assert!(x[0] > 0. && x[0] == -x[1]);
        }
        assert_eq!(m.lanes[0].pos, 0.);
        m.stop_preview();
        assert_eq!(m.lanes[1].params.region, r);
        assert_eq!(m.lanes[1].params.mute, 1);
        assert_eq!(m.lanes[1].params.mode, 2);
    }
    #[test]
    fn compare_only_affects_preview() {
        let mut m = Mixer::default();
        m.lanes[0].audio = vec![[0.25, -0.25]; 48000];
        m.lanes[0].original = vec![[0.75, -0.75]; 48000];
        m.preview(
            0,
            Region {
                end: 48000,
                ..Default::default()
            },
        );
        m.prepare();
        for (weights, expected) in [([0., 1.], 0.75), ([-1., 1.], 0.5), ([1., 0.], 0.25)] {
            m.compare(weights);
            for _ in 0..6000 {
                m.tick();
            }
            assert!((m.tick()[0] - expected).abs() < 0.0001);
        }
        m.compare([0., 1.]);
        m.stop_preview();
        m.prepare();
        for _ in 0..6000 {
            m.tick();
        }
        assert!((m.tick()[0] - 0.25).abs() < 0.0001);
    }
    #[test]
    fn seeded_replay_and_solo() {
        let mut m = Mixer::default();
        m.lanes[0].audio = vec![[0.25, -0.25]; 512];
        m.lanes[0].params = Params {
            mode: 1,
            min_wait: 0.01,
            max_wait: 0.03,
            ..Default::default()
        };
        m.lanes[1].audio = vec![[0.5, 0.5]; 1024];
        m.lanes[0].params.solo = 1;
        m.prepare();
        let a: Vec<_> = (0..10000).map(|_| m.tick()).collect();
        assert!(a.iter().any(|x| x[0] > 0.1));
        assert!(a.iter().all(|x| x[0] >= 0. && x[1] <= 0.));
        for l in &mut m.lanes {
            l.rewind()
        }
        m.prepare();
        for frame in a {
            assert_eq!(frame, m.tick())
        }
    }
}
