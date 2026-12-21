//! See drift.h for pointer lifetimes and threading requirements.
use drift_engine::{Frame, Params, LANES, RATE};
use drift_native::{Command, Host, Status};
use std::sync::{atomic::Ordering::*, Arc};
use std::{ptr, slice};

#[no_mangle]
unsafe extern "C" fn drift_open(error: *mut u8) -> *mut Host {
    match Host::open() {
        Ok(h) => Box::into_raw(Box::new(h)),
        Err(e) => {
            if !error.is_null() {
                let n = e.len().min(511);
                ptr::copy_nonoverlapping(e.as_ptr(), error, n);
                *error.add(n) = 0;
            }
            ptr::null_mut()
        }
    }
}
#[no_mangle]
unsafe extern "C" fn drift_close(h: *mut Host) {
    if !h.is_null() {
        drop(Box::from_raw(h))
    }
}
#[no_mangle]
extern "C" fn drift_play(h: Option<&mut Host>, on: bool) -> bool {
    h.is_some_and(|h| h.send(Command::Play(on)))
}
#[no_mangle]
extern "C" fn drift_preview(h: Option<&mut Host>, i: u32, r: drift_engine::Region) -> bool {
    (i as usize) < LANES
        && r.end > 0
        && r.valid(RATE * 600)
        && h.is_some_and(|h| h.send(Command::Preview(i as usize, r, 0)))
}
#[no_mangle]
extern "C" fn drift_preview_once(
    h: Option<&mut Host>,
    i: u32,
    r: drift_engine::Region,
    token: u64,
) -> bool {
    token != 0
        && (i as usize) < LANES
        && r.end > 0
        && r.valid(RATE * 600)
        && h.is_some_and(|h| h.send(Command::Preview(i as usize, r, token)))
}
#[no_mangle]
extern "C" fn drift_finished_preview(h: Option<&Host>) -> u64 {
    h.map_or(0, |h| h.status.finished_preview.load(Relaxed))
}
#[no_mangle]
extern "C" fn drift_mix(h: Option<&mut Host>, monitor: f32, wind: f32) -> bool {
    (0.0..=1.).contains(&monitor)
        && (0.0..=1.).contains(&wind)
        && h.is_some_and(|h| h.send(Command::Mix(monitor, wind)))
}
#[no_mangle]
extern "C" fn drift_edit(h: Option<&mut Host>, i: u32, p: Params) -> bool {
    (i as usize) < LANES && p.valid() && h.is_some_and(|h| h.send(Command::Set(i as usize, p)))
}
#[no_mangle]
unsafe extern "C" fn drift_load(
    h: Option<&mut Host>,
    i: u32,
    p: Params,
    data: *const Frame,
    n: u32,
) -> bool {
    drift_load_pair(h, i, p, data, ptr::null(), n)
}
#[no_mangle]
unsafe extern "C" fn drift_load_pair(
    h: Option<&mut Host>,
    i: u32,
    p: Params,
    data: *const Frame,
    dry: *const Frame,
    n: u32,
) -> bool {
    if i as usize >= LANES
        || !p.valid()
        || !p.region.valid(n as usize)
        || n as usize > RATE * 600
        || (n > 0 && (data.is_null() || n < 8))
    {
        return false;
    }
    let audio = if n == 0 {
        vec![]
    } else {
        slice::from_raw_parts(data, n as usize).to_vec()
    };
    let original = if dry.is_null() {
        vec![]
    } else {
        slice::from_raw_parts(dry, n as usize).to_vec()
    };
    h.is_some_and(|h| h.send(Command::Load(i as usize, audio, original, p)))
}
#[no_mangle]
unsafe extern "C" fn drift_demo(i: u32, data: *mut Frame, n: u32) -> bool {
    if data.is_null() || i > 3 || n as usize > RATE * 60 {
        return false;
    }
    drift_engine::demo(i as usize, slice::from_raw_parts_mut(data, n as usize));
    true
}
#[no_mangle]
unsafe extern "C" fn drift_poll(
    h: Option<&mut Host>,
    elapsed: *mut u64,
    history: *mut u64,
    peak: *mut f32,
    positions: *mut u64,
) -> bool {
    let Some(h) = h else { return false };
    if elapsed.is_null() || history.is_null() || peak.is_null() || positions.is_null() {
        return false;
    }
    h.collect();
    let s = &h.status;
    *elapsed = s.elapsed.load(Relaxed);
    *history = s.history.end();
    *peak = f32::from_bits(s.peak.swap(0, Relaxed));
    for (i, p) in s.positions.iter().enumerate() {
        *positions.add(i) = p.load(Relaxed)
    }
    !s.failed.load(Acquire)
}
struct Take(Arc<Status>, u64, u32);
#[no_mangle]
unsafe extern "C" fn drift_capture(h: Option<&mut Host>, seconds: u32, n: *mut u32) -> *mut Take {
    let Some(h) = h else { return ptr::null_mut() };
    let end = h.status.history.end();
    if end == 0 || n.is_null() || !(1..=60).contains(&seconds) {
        return ptr::null_mut();
    }
    *n = end.min(seconds as u64 * RATE as u64) as u32;
    Box::into_raw(Box::new(Take(h.status.clone(), end, seconds)))
}
#[no_mangle]
unsafe extern "C" fn drift_read(t: *mut Take, left: *mut f32, right: *mut f32, n: u32) -> bool {
    if t.is_null() {
        return false;
    }
    let t = Box::from_raw(t);
    if left.is_null() || right.is_null() {
        return false;
    }
    let Some(data) = t.0.history.snapshot(t.1, t.2) else {
        return false;
    };
    if data.len() != n as usize {
        return false;
    }
    for (i, x) in data.iter().enumerate() {
        *left.add(i) = x[0];
        *right.add(i) = x[1]
    }
    true
}

#[no_mangle]
unsafe extern "C" fn drift_repair(
    src: *const Frame,
    out: *mut Frame,
    n: u32,
    edits: *const drift_engine::repair::Edit,
    count: u32,
    hp: f32,
    notch: f32,
) -> bool {
    if src.is_null()
        || out.is_null()
        || !(8..=RATE * 600).contains(&(n as usize))
        || (count != 0 && edits.is_null())
    {
        return false;
    }
    let edits = if count == 0 {
        &[]
    } else {
        slice::from_raw_parts(edits, count as usize)
    };
    drift_engine::repair::render(
        slice::from_raw_parts(src, n as usize),
        slice::from_raw_parts_mut(out, n as usize),
        edits,
        hp,
        notch,
    )
}

// Attenuate only the louder side for RMS matching. Silence has no match.
#[no_mangle]
unsafe extern "C" fn drift_match(dry: *const Frame, wet: *const Frame, n: u32) -> f32 {
    if dry.is_null() || wet.is_null() || n as usize > RATE * 600 {
        return 1.;
    }
    let energy = |p: *const Frame| {
        slice::from_raw_parts(p, n as usize)
            .iter()
            .flatten()
            .map(|&x| (x as f64).powi(2))
            .sum::<f64>()
    };
    let a = energy(dry);
    let b = energy(wet);
    if a < 1e-12 || b < 1e-12 {
        1.
    } else {
        (a / b).sqrt() as f32
    }
}
#[no_mangle]
extern "C" fn drift_compare(h: Option<&mut Host>, wet: f32, dry: f32) -> bool {
    (-1.0..=1.).contains(&wet)
        && (0.0..=1.).contains(&dry)
        && h.is_some_and(|h| h.send(Command::Compare([wet, dry])))
}

struct Render {
    mixer: drift_engine::Mixer,
    cursor: usize,
}
#[no_mangle]
extern "C" fn drift_render_new(wind: f32) -> *mut Render {
    if !(0.0..=1.).contains(&wind) {
        return ptr::null_mut();
    }
    let mut mixer = drift_engine::Mixer::default();
    mixer.wind = wind;
    Box::into_raw(Box::new(Render { mixer, cursor: 0 }))
}
#[no_mangle]
unsafe extern "C" fn drift_render_add(
    render: Option<&mut Render>,
    id: u32,
    p: Params,
    data: *const Frame,
    n: u32,
) -> bool {
    let Some(r) = render else { return false };
    if id as usize >= LANES
        || data.is_null()
        || !(8..=RATE * 600).contains(&(n as usize))
        || !p.valid()
        || !p.region.valid(n as usize)
    {
        return false;
    }
    let l = &mut r.mixer.lanes[id as usize];
    l.audio = slice::from_raw_parts(data, n as usize).to_vec();
    l.params = p;
    l.rewind();
    true
}
#[no_mangle]
unsafe extern "C" fn drift_render_free(render: *mut Render) {
    if !render.is_null() {
        drop(Box::from_raw(render))
    }
}
#[no_mangle]
unsafe extern "C" fn drift_render_block(
    render: Option<&mut Render>,
    id: i32,
    bake: bool,
    left: *mut f32,
    right: *mut f32,
    n: u32,
) -> bool {
    let Some(r) = render else { return false };
    if !(-1..LANES as i32).contains(&id) || left.is_null() || right.is_null() {
        return false;
    }
    r.mixer.prepare();
    for i in 0..n as usize {
        let frame = if id < 0 {
            r.mixer.tick()
        } else {
            r.mixer.lanes[id as usize].single_pass(r.cursor, bake)
        };
        *left.add(i) = frame[0];
        *right.add(i) = frame[1];
        r.cursor += 1;
    }
    true
}
#[no_mangle]
unsafe extern "C" fn drift_listen(host: Option<&mut Host>, data: *const Frame, n: u32) -> bool {
    if n as usize > RATE * 600 || (n != 0 && data.is_null()) {
        return false;
    }
    let audio = if n == 0 {
        vec![]
    } else {
        slice::from_raw_parts(data, n as usize).to_vec()
    };
    host.is_some_and(|h| h.send(Command::Listen(audio)))
}
#[no_mangle]
unsafe extern "C" fn drift_levels(host: Option<&mut Host>, meters: *mut f32) -> bool {
    let Some(h) = host else { return false };
    if meters.is_null() {
        return false;
    }
    for (i, m) in h.status.meters.iter().enumerate() {
        *meters.add(i) = f32::from_bits(m.swap(0, Relaxed));
    }
    h.status.listening.load(Relaxed)
}

use drift_engine::extend::{self, Job, Mark, Plan};
#[no_mangle]
extern "C" fn drift_job_new() -> *mut Job {
    Box::into_raw(Box::default())
}
#[no_mangle]
unsafe extern "C" fn drift_job_free(job: *mut Job) {
    if !job.is_null() {
        drop(Box::from_raw(job))
    }
}
#[no_mangle]
extern "C" fn drift_job_cancel(job: &Job) {
    job.cancelled.store(true, Relaxed)
}
#[no_mangle]
extern "C" fn drift_job_progress(job: &Job) -> u32 {
    job.progress.load(Relaxed)
}
#[no_mangle]
unsafe extern "C" fn drift_extend(
    job: &Job,
    src: *const Frame,
    n: u32,
    out: *mut Frame,
    len: u32,
    marks: *const Mark,
    count: u32,
    p: Plan,
) -> u32 {
    if src.is_null()
        || out.is_null()
        || marks.is_null()
        || count > 256
        || n as usize > 600 * RATE
        || len as usize > 600 * RATE
    {
        return 1;
    }
    match extend::render(
        slice::from_raw_parts(src, n as usize),
        slice::from_raw_parts_mut(out, len as usize),
        slice::from_raw_parts(marks, count as usize),
        p,
        job,
    ) {
        Ok(()) => 0,
        Err(e) => e as u32,
    }
}

#[no_mangle]
extern "C" fn drift_job_cancelled(job: &Job) -> bool {
    job.cancelled.load(Relaxed)
}
