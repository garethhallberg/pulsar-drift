use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
use drift_engine::{Frame, Mixer, Params, LANES, RATE};
use rtrb::{Consumer, Producer, RingBuffer};
use std::sync::{
    atomic::{AtomicBool, AtomicU32, AtomicU64, Ordering::*},
    Arc,
};

const CAPACITY: usize = 65 * RATE;
pub struct History {
    data: Box<[AtomicU64]>,
    end: AtomicU64,
}
impl History {
    fn new() -> Self {
        Self {
            data: (0..CAPACITY).map(|_| AtomicU64::new(0)).collect(),
            end: AtomicU64::new(0),
        }
    }
    fn push(&self, i: u64, x: Frame) {
        let bits = x[0].to_bits() as u64 | ((x[1].to_bits() as u64) << 32);
        self.data[i as usize % CAPACITY].store(bits, Relaxed);
        self.end.store(i + 1, Release)
    }
    pub fn end(&self) -> u64 {
        self.end.load(Acquire)
    }
    // Five seconds of spare capacity protect the snapshot while the worker copies.
    // Reject a stalled reader instead of publishing a partially overwritten take.
    pub fn snapshot(&self, end: u64, seconds: u32) -> Option<Vec<Frame>> {
        if end == 0 || end > self.end() || !(1..=60).contains(&seconds) {
            return None;
        }
        let start = end.saturating_sub(seconds as u64 * RATE as u64);
        let data = (start..end)
            .map(|i| {
                let v = self.data[i as usize % CAPACITY].load(Relaxed);
                [f32::from_bits(v as u32), f32::from_bits((v >> 32) as u32)]
            })
            .collect();
        std::sync::atomic::fence(SeqCst);
        (self.end() - start < CAPACITY as u64).then_some(data)
    }
}
pub enum Command {
    Load(usize, Vec<Frame>, Vec<Frame>, Params),
    Compare(Frame),
    Set(usize, Params),
    Play(bool),
    Preview(usize, drift_engine::Region, u64),
    Mix(f32, f32),
    Listen(Vec<Frame>),
}
pub struct Status {
    pub history: History,
    pub elapsed: AtomicU64,
    pub peak: AtomicU32,
    pub meters: [AtomicU32; LANES],
    pub finished_preview: AtomicU64,
    pub listening: AtomicBool,
    pub positions: [AtomicU64; LANES],
    pub failed: AtomicBool,
}
impl Default for Status {
    fn default() -> Self {
        Self {
            history: History::new(),
            elapsed: 0.into(),
            peak: 0.into(),
            meters: Default::default(),
            finished_preview: 0.into(),
            listening: false.into(),
            positions: Default::default(),
            failed: false.into(),
        }
    }
}
struct Player {
    mixer: Mixer,
    library: Vec<Frame>,
    cursor: f64,
    commands: Consumer<Command>,
    retired: Producer<(Vec<Frame>, Vec<Frame>)>,
    status: Arc<Status>,
    once: Option<(usize, u64)>,
    playing: bool,
    volume: f32,
    target: f32,
    elapsed: u64,
    total: u64,
    phase: f64,
    previous: Frame,
    next: Frame,
}
impl Player {
    fn stop(&mut self) {
        self.once = None;
        self.playing = false;
        self.mixer.stop_preview();
        self.elapsed = 0;
        self.phase = 1.;
        self.next = [0.; 2];
        self.previous = [0.; 2];
        for lane in &mut self.mixer.lanes {
            lane.rewind();
        }
    }
    fn commands(&mut self) {
        // Each command can retire at most one allocation. Leave pending commands
        // queued if the control thread hasn't collected old sources yet.
        for _ in 0..64 {
            if self.retired.slots() == 0 {
                break;
            }
            let Ok(cmd) = self.commands.pop() else { break };
            match cmd {
                Command::Listen(audio) => {
                    let old = std::mem::replace(&mut self.library, audio);
                    let _ = self.retired.push((old, vec![]));
                    self.cursor = 0.;
                }
                Command::Compare(weights) => self.mixer.compare(weights),
                Command::Load(i, a, original, p) => {
                    if let Some((_, token)) = self.once {
                        self.stop();
                        self.status.finished_preview.store(token, Relaxed);
                    }
                    self.mixer.stop_preview();
                    let lane = &mut self.mixer.lanes[i];
                    if !p.region.valid(a.len())
                        || (!original.is_empty() && original.len() != a.len())
                    {
                        let _ = self.retired.push((a, original));
                        continue;
                    }
                    let old = std::mem::replace(&mut lane.audio, a);
                    let dry = std::mem::replace(&mut lane.original, original);
                    let _ = self.retired.push((old, dry));
                    lane.params = p;
                    lane.rewind()
                }
                Command::Set(i, p) => {
                    let lane = &mut self.mixer.lanes[i];
                    if !p.region.valid(lane.audio.len()) {
                        continue;
                    }
                    let reset = lane.params.region != p.region
                        || lane.params.mode != p.mode
                        || lane.params.seed != p.seed;
                    lane.params = p;
                    if reset {
                        lane.rewind()
                    }
                }
                Command::Preview(i, r, token) => {
                    self.stop();
                    if !r.valid(self.mixer.lanes[i].audio.len()) {
                        self.status.finished_preview.store(token, Relaxed);
                        continue;
                    }
                    self.mixer.preview(i, r);
                    if token != 0 {
                        self.mixer.lanes[i].params.mode = 2;
                        self.once = Some((i, token));
                    }
                    self.playing = true;
                }
                Command::Play(on) => {
                    self.stop();
                    self.playing = on;
                }
                Command::Mix(volume, wind) => {
                    self.target = volume;
                    self.mixer.wind = wind
                }
            }
        }
    }
    fn render(&mut self, data: &mut [f32], channels: usize, step: f64) {
        self.commands();
        self.mixer.prepare();
        let mut peak = 0f32;
        data.fill(0.);
        if self.playing {
            'audio: for frame in data.chunks_exact_mut(channels) {
                while self.phase >= 1. {
                    if let Some((id, token)) = self.once {
                        if self.mixer.lanes[id].wait == usize::MAX {
                            self.stop();
                            self.status.finished_preview.store(token, Relaxed);
                            break 'audio;
                        }
                    }
                    self.previous = self.next;
                    self.next = self.mixer.tick();
                    self.status.history.push(self.total, self.next);
                    self.total += 1;
                    self.elapsed += 1;
                    self.phase -= 1.;
                }
                self.volume += 0.004 * (self.target - self.volume);
                for (c, sample) in frame.iter_mut().take(2).enumerate() {
                    let x =
                        self.previous[c] + (self.next[c] - self.previous[c]) * self.phase as f32;
                    peak = peak.max(x.abs());
                    *sample = (x * self.volume).clamp(-1., 1.);
                }
                self.phase += step;
            }
        }
        // Library listening is monitor-only and never changes scene history.
        if self.cursor < self.library.len() as f64 {
            for frame in data.chunks_exact_mut(channels) {
                let i = self.cursor as usize;
                if i >= self.library.len() {
                    break;
                }
                let frac = (self.cursor - i as f64) as f32;
                let edge = (self.cursor.min(self.library.len() as f64 - self.cursor) / 240.).min(1.)
                    as f32;
                if !self.playing {
                    self.volume += 0.004 * (self.target - self.volume);
                }
                for (c, sample) in frame.iter_mut().take(2).enumerate() {
                    let a = self.library[i][c];
                    let b = self.library[(i + 1).min(self.library.len() - 1)][c];
                    *sample = (*sample + (a + (b - a) * frac) * self.volume * edge).clamp(-1., 1.);
                }
                self.cursor += step;
            }
        }
        self.status
            .listening
            .store(self.cursor < self.library.len() as f64, Relaxed);
        for (meter, lane) in self.status.meters.iter().zip(&mut self.mixer.lanes) {
            meter.fetch_max(lane.peak.to_bits(), Relaxed);
            lane.peak = 0.;
        }
        self.status.elapsed.store(self.elapsed, Relaxed);
        self.status.peak.fetch_max(peak.to_bits(), Relaxed);
        for (pos, l) in self.status.positions.iter().zip(&self.mixer.lanes) {
            pos.store(if l.wait > 0 { u64::MAX } else { l.pos as u64 }, Relaxed)
        }
    }
}

pub struct Host {
    _stream: cpal::Stream,
    pub status: Arc<Status>,
    tx: Producer<Command>,
    retired: Consumer<(Vec<Frame>, Vec<Frame>)>,
}
impl Host {
    pub fn open() -> Result<Self, String> {
        let device = cpal::default_host()
            .default_output_device()
            .ok_or("No output device")?;
        let config = device.default_output_config().map_err(|e| e.to_string())?;
        if config.sample_format() != cpal::SampleFormat::F32 || config.channels() < 2 {
            return Err("Select a stereo floating-point output".into());
        }
        let channels = config.channels() as usize;
        let step = RATE as f64 / config.sample_rate() as f64;
        let (tx, commands) = RingBuffer::new(512);
        let (back, retired) = RingBuffer::new(512);
        let status = Arc::new(Status::default());
        let errors = status.clone();
        let mut player = Player {
            mixer: Mixer::default(),
            library: vec![],
            cursor: 0.,
            commands,
            retired: back,
            status: status.clone(),
            once: None,
            playing: false,
            volume: 0.,
            target: 0.5,
            elapsed: 0,
            total: 0,
            phase: 1.,
            previous: [0.; 2],
            next: [0.; 2],
        };
        let stream = device
            .build_output_stream(
                config.into(),
                move |data: &mut [f32], _| player.render(data, channels, step),
                move |_| errors.failed.store(true, Release),
                None,
            )
            .map_err(|e| e.to_string())?;
        stream.play().map_err(|e| e.to_string())?;
        Ok(Self {
            _stream: stream,
            status,
            tx,
            retired,
        })
    }
    pub fn collect(&mut self) {
        while self.retired.pop().is_ok() {}
    }
    pub fn send(&mut self, c: Command) -> bool {
        self.collect();
        self.tx.push(c).is_ok()
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn capture_after_stop_across_wrap() {
        let (mut tx, commands) = RingBuffer::new(8);
        let (retired, _rx) = RingBuffer::new(8);
        let status = Arc::new(Status::default());
        let mut p = Player {
            mixer: Default::default(),
            library: vec![],
            cursor: 0.,
            commands,
            retired,
            status: status.clone(),
            once: None,
            playing: true,
            volume: 0.,
            target: 0.,
            elapsed: 0,
            total: 0,
            phase: 1.,
            previous: [0.; 2],
            next: [0.; 2],
        };
        p.mixer.lanes[0].audio = (0..11003).map(|i| [i as f32 / 12000., -0.5]).collect();
        p.mixer.lanes[1].audio = vec![[0.2, 0.2]; 3000];
        p.mixer.lanes[1].params.mode = 1;
        let mut reference = Mixer::default();
        for (a, b) in reference.lanes.iter_mut().zip(&p.mixer.lanes) {
            a.audio = b.audio.clone();
            a.params = b.params
        }
        reference.prepare();
        let mut data = vec![0.; 2 * RATE];
        for i in 0..71 {
            p.render(&mut data, 2, 1.);
            assert!(data.iter().all(|x| *x == 0.));
            if i == 0 {
                assert_eq!(
                    status.history.snapshot(RATE as u64, 60).unwrap().len(),
                    RATE
                )
            }
        }
        assert!(tx.push(Command::Play(false)).is_ok());
        p.render(&mut data, 2, 1.);
        let take = status.history.snapshot(status.history.end(), 30).unwrap();
        assert_eq!(take.len(), 30 * RATE);
        for _ in 0..41 * RATE {
            reference.tick();
        }
        for x in take {
            assert_eq!(x, reference.tick())
        }
        assert!(status.history.snapshot(RATE as u64, 5).is_none());
    }
}
