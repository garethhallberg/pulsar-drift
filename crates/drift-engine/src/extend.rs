//! Offline ambience assembly. All indices are stereo frames on the 48 kHz source clock.
use crate::{random, Frame, RATE};
use std::ops::Range;
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering::Relaxed};

const MIN: usize = RATE / 2;
const FADE: usize = RATE / 10;

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct Mark {
    pub start: u32,
    pub end: u32,
    pub event: u32,
}
#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct Plan {
    pub start: u32,
    pub end: u32,
    pub seed: u32,
    pub preserve: u32,
    pub wrap: u32,
    pub min_wait: f32,
    pub max_wait: f32,
    pub db: f32,
    pub pan: f32,
    pub rate: f32,
}
#[derive(Default)]
pub struct Job {
    pub cancelled: AtomicBool,
    pub progress: AtomicU32,
}
#[derive(Debug, PartialEq)]
#[repr(u32)]
pub enum Error {
    Invalid = 1,
    NoBed,
    TooShort,
    Cancelled,
    Conflict,
}

impl Job {
    fn check(&self) -> Result<(), Error> {
        if self.cancelled.load(Relaxed) {
            Err(Error::Cancelled)
        } else {
            Ok(())
        }
    }
}

// Remove event intervals from the bed even when a user marks the whole recording.
fn backgrounds(marks: &[Mark]) -> Vec<Range<usize>> {
    let mut edges = Vec::new();
    for m in marks {
        let d = if m.event == 0 { (1, 0) } else { (0, 1) };
        edges.push((m.start as usize, d.0, d.1));
        edges.push((m.end as usize, -d.0, -d.1));
    }
    edges.sort_unstable();
    let (mut bed, mut event, mut last) = (0, 0, 0);
    let mut ranges: Vec<Range<usize>> = vec![];
    for (x, b, e) in edges {
        if x > last && bed > 0 && event == 0 {
            match ranges.last_mut() {
                Some(r) if r.end == last => r.end = x,
                _ => ranges.push(last..x),
            }
        }
        last = x;
        bed += b;
        event += e;
    }
    ranges.retain(|r| r.len() >= MIN);
    ranges
}

// Stereo energy and first-difference energy estimate level and brightness.
fn profile(frames: &[Frame]) -> (f64, f64) {
    let (mut energy, mut bright) = (1e-12f64, 1e-12f64);
    for pair in frames.windows(2).step_by(8) {
        for (c, sample) in pair[1].iter().enumerate() {
            let x = *sample as f64;
            energy += x * x;
            bright += (x - pair[0][c] as f64).powi(2);
        }
    }
    (energy.ln(), (bright / energy).ln())
}

fn mix(a: Frame, b: Frame, t: f32) -> Frame {
    let u = t * t * (3. - 2. * t);
    [a[0] * (1. - u) + b[0] * u, a[1] * (1. - u) + b[1] * u]
}

fn pick(seed: &mut u32, n: usize) -> usize {
    (random(seed) as f64 * n as f64) as usize
}

pub fn render(
    source: &[Frame],
    out: &mut [Frame],
    marks: &[Mark],
    plan: Plan,
    job: &Job,
) -> Result<(), Error> {
    job.check()?;
    let a = plan.start as usize;
    let b = plan.end as usize;
    let n = out.len();
    if a >= b
        || b > source.len()
        || !(RATE..=600 * RATE).contains(&n)
        || marks.len() > 256
        || !(0.0..=600.).contains(&plan.min_wait)
        || !(plan.min_wait..=600.).contains(&plan.max_wait)
        || !(0.0..=12.).contains(&plan.db)
        || !(0.0..=1.).contains(&plan.pan)
        || !(0.0..=0.1).contains(&plan.rate)
        || marks.iter().any(|m| {
            m.start < plan.start
                || m.end > plan.end
                || m.end.saturating_sub(m.start) < 480
                || m.event > 1
        })
    {
        return Err(Error::Invalid);
    }
    let beds = backgrounds(marks);
    if beds.is_empty() {
        return Err(Error::NoBed);
    }
    let events: Vec<_> = marks.iter().filter(|m| m.event != 0).collect();
    let opening = if plan.preserve != 0 { b - a } else { 0 };
    if opening != 0 && (opening < MIN || opening + MIN > n) {
        return Err(Error::TooShort);
    }
    if opening != 0
        && events
            .iter()
            .any(|m| m.end as usize > b - FADE || (plan.wrap != 0 && (m.start as usize) < a + FADE))
    {
        return Err(Error::Conflict);
    }
    let mut seed = plan.seed;
    out[..opening].copy_from_slice(&source[a..a + opening]);
    let mut filled = opening;
    let mut previous = None;
    let mut lead = None;
    while filled < n {
        job.check()?;
        let overlap = if filled == 0 { 0 } else { FADE };
        let target = profile(&out[filled - overlap..filled]);
        let mut best = (f64::INFINITY, 0, 0);
        for _ in 0..12 {
            let mut k = pick(&mut seed, beds.len());
            if beds.len() > 1 && previous == Some(k) {
                k = (k + 1) % beds.len()
            }
            let r = &beds[k];
            let start = r.start + pick(&mut seed, 1 + (r.len() - MIN) / 2);
            let (level, colour) = profile(&source[start..start + FADE]);
            let score = if overlap == 0 {
                0.
            } else {
                (level - target.0).abs() + 0.7 * (colour - target.1).abs()
            };
            if score < best.0 {
                best = (score, k, start)
            }
        }
        let (_, k, start) = best;
        if filled == 0 && start - beds[k].start >= FADE {
            lead = Some(start - FADE);
        }
        previous = Some(k);
        let available = (beds[k].end - start).min(6 * RATE);
        let min = available.min(2 * RATE);
        let count =
            (available - pick(&mut seed, 1 + (available - min) * 2 / 3)).min(n - filled + overlap);
        let dest = filled - overlap;
        for i in 0..overlap {
            out[dest + i] = mix(
                out[dest + i],
                source[start + i],
                i as f32 / (overlap - 1) as f32,
            );
        }
        out[filled..dest + count].copy_from_slice(&source[start + overlap..start + count]);
        filled = dest + count;
        job.progress.store((70 * filled / n) as u32, Relaxed);
    }

    // These are recorded events with ambience already present. Replace the
    // background through each event instead of stacking two noise floors.
    let mut next = opening.max(FADE);
    let mut prior = None;
    while !events.is_empty() {
        job.check()?;
        let wait = plan.min_wait + random(&mut seed) * (plan.max_wait - plan.min_wait);
        next += (wait * RATE as f32).round() as usize;
        if next >= n - FADE {
            break;
        }
        let speed = 1. + (random(&mut seed) as f64 * 2. - 1.) * plan.rate as f64;
        let mut k = pick(&mut seed, events.len());
        if events.len() > 1 && prior == Some(k) {
            k = (k + 1) % events.len()
        }
        let Some((index, len)) = (0..events.len()).find_map(|j| {
            let i = (k + j) % events.len();
            let len = ((events[i].end - events[i].start) as f64 / speed).ceil() as usize;
            (next + len <= n - FADE).then_some((i, len))
        }) else {
            break;
        };
        prior = Some(index);
        let m = events[index];
        let gain = pulsar_dsp::fx::db_to_gain(-random(&mut seed) * plan.db);
        let pan = (2. * random(&mut seed) - 1.) * plan.pan;
        let gains = [gain * (1. - pan.max(0.)), gain * (1. + pan.min(0.))];
        let edge = FADE.min(len / 4);
        for i in 0..len {
            if i % 16384 == 0 {
                job.check()?
            }
            let t = i as f64 * speed;
            let j = m.start as usize + t as usize;
            let x = source[j];
            let y = source[(j + 1).min(m.end as usize - 1)];
            let f = t.fract() as f32;
            let sample = std::array::from_fn(|c| (x[c] + (y[c] - x[c]) * f) * gains[c]);
            let blend = i.min(len - 1 - i).min(edge) as f32 / edge as f32;
            out[next + i] = mix(out[next + i], sample, blend);
        }
        next += len;
        job.progress.store((70 + 25 * next / n) as u32, Relaxed);
    }
    if plan.wrap != 0 {
        // Keep the start intact. Approach it from the immediately preceding
        // source bed when available, otherwise reflect a short piece of the head.
        let len = if lead.is_some() { FADE } else { RATE / 50 };
        for i in 0..len {
            let x = if let Some(start) = lead {
                source[start + i]
            } else {
                out[len - 1 - i]
            };
            out[n - len + i] = mix(out[n - len + i], x, i as f32 / (len - 1) as f32);
        }
    }
    job.check()?;
    job.progress.store(96, Relaxed);
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    fn plan() -> Plan {
        Plan {
            end: 10 * RATE as u32,
            seed: 57,
            min_wait: 2.,
            max_wait: 4.,
            ..Default::default()
        }
    }
    fn marks() -> [Mark; 2] {
        [
            Mark {
                start: 0,
                end: 480000,
                event: 0,
            },
            Mark {
                start: 96000,
                end: 144000,
                event: 1,
            },
        ]
    }
    #[test]
    fn protects_opening_and_excludes_events_even_with_overlapping_marks() {
        let mut src = vec![[0.1, -0.1]; RATE * 10];
        src[96000..144000].fill([0.9, -0.9]);
        let mut output = vec![[0.; 2]; RATE * 180];
        let p = Plan {
            preserve: 1,
            wrap: 1,
            min_wait: 180.,
            max_wait: 180.,
            ..plan()
        };
        let job = Job::default();
        render(&src, &mut output, &marks(), p, &job).unwrap();
        assert_eq!(output.len(), 8_640_000);
        assert_eq!(&output[..RATE * 10 - FADE], &src[..RATE * 10 - FADE]);
        assert!(output[RATE * 10..]
            .iter()
            .all(|x| (x[0] - 0.1).abs() < 1e-6 && x[0] == -x[1]));
        assert_eq!(output.first(), output.last());
        assert_eq!(job.progress.load(Relaxed), 96);
    }
    #[test]
    fn deterministic_intact_events() {
        let mut src = vec![[0., 0.]; 10 * RATE];
        src[96000..144000].fill([0.6, -0.2]);
        let make = |seed| {
            let mut result = vec![[0.; 2]; RATE * 20];
            render(
                &src,
                &mut result,
                &marks(),
                Plan { seed, ..plan() },
                &Job::default(),
            )
            .unwrap();
            result
        };
        let a = make(42);
        assert_eq!(a, make(42));
        assert_ne!(a, make(43));
        // The first event frame has zero weight during the crossfade.
        let i = a.iter().position(|x| x[0] > 0.).unwrap() - 1;
        assert!((2 * RATE..5 * RATE).contains(&i));
        assert!(a[i + FADE..i + RATE - FADE]
            .iter()
            .all(|x| *x == [0.6, -0.2]));
        assert_eq!(a[i + RATE], [0., 0.]);
    }
    #[test]
    fn rejects_bad_inputs_and_cancels() {
        let src = vec![[0.; 2]; 10 * RATE];
        let mut out = vec![[0.; 2]; RATE];
        let job = Job::default();
        assert_eq!(
            render(&src, &mut out, &marks()[1..], plan(), &job),
            Err(Error::NoBed)
        );
        assert_eq!(
            render(
                &src,
                &mut out,
                &marks(),
                Plan {
                    preserve: 1,
                    ..plan()
                },
                &job
            ),
            Err(Error::TooShort)
        );
        job.cancelled.store(true, Relaxed);
        assert_eq!(
            render(&src, &mut out, &marks(), plan(), &job),
            Err(Error::Cancelled)
        );
    }
}
