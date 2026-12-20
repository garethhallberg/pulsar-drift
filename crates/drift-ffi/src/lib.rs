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
        && h.is_some_and(|h| h.send(Command::Preview(i as usize, r)))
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
    h.is_some_and(|h| h.send(Command::Load(i as usize, audio, p)))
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
