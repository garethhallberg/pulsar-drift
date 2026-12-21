#ifndef DRIFT_H
#define DRIFT_H
#include <stdint.h>
#include <stdbool.h>

typedef struct DriftHost DriftHost;
typedef struct DriftTake DriftTake;
typedef struct { uint32_t start, end, fade_in, fade_out, reverse, crossfade; } DriftRegion;
typedef struct {
    float gain, pan, speed, distance, min_wait, max_wait, wind;
    uint32_t mode, mute, solo, seed;
    DriftRegion region;
} DriftParams;

// Host calls are serialised on the main thread. Error buffer is 512 bytes.
DriftHost *drift_open(char *error);
void drift_close(DriftHost *);
bool drift_play(DriftHost *, bool);
bool drift_preview_once(DriftHost *, uint32_t lane, DriftRegion, uint64_t token);
uint64_t drift_finished_preview(const DriftHost *);
bool drift_preview(DriftHost *, uint32_t lane, DriftRegion);
bool drift_mix(DriftHost *, float monitor, float wind);
bool drift_edit(DriftHost *, uint32_t lane, DriftParams);
bool drift_load(DriftHost *, uint32_t lane, DriftParams, const float *interleaved, uint32_t frames);
bool drift_demo(uint32_t voice, float *interleaved, uint32_t frames);
bool drift_poll(DriftHost *, uint64_t *elapsed, uint64_t *history, float *peak, uint64_t *positions8);
// A take retains its own history reference. Consume exactly once off the main thread.
DriftTake *drift_capture(DriftHost *, uint32_t seconds, uint32_t *frames);
bool drift_read(DriftTake *, float *left, float *right, uint32_t frames);
// Offline render. Input and output are separate interleaved stereo buffers.
typedef struct { uint32_t start, end, fade, donor; float db; } DriftRepair;
bool drift_repair(const float *src, float *out, uint32_t frames, const DriftRepair *edits, uint32_t count, float hp, float notch);
bool drift_load_pair(DriftHost *, uint32_t lane, DriftParams, const float *wet, const float *dry, uint32_t frames);
float drift_match(const float *dry, const float *wet, uint32_t frames);
bool drift_compare(DriftHost *, float wet, float dry);
// Offline handles stay on one background thread and never own a device.
// lane = -1 renders the full scene, otherwise render one pre-fader source.
typedef struct DriftRender DriftRender;
DriftRender *drift_render_new(float wind);
bool drift_render_add(DriftRender *, uint32_t lane, DriftParams, const float *, uint32_t frames);
bool drift_render_block(DriftRender *, int32_t lane, bool bake, float *left, float *right, uint32_t frames);
void drift_render_free(DriftRender *);
bool drift_listen(DriftHost *, const float *, uint32_t frames);
bool drift_levels(DriftHost *, float *meters8);
// One worker owns the buffers. Only progress and cancellation may run concurrently.
typedef struct DriftJob DriftJob;
typedef struct { uint32_t start, end, event; } DriftMark;
typedef struct {
    uint32_t start, end, seed, preserve, wrap;
    float min_wait, max_wait, db, pan, rate;
} DriftPlan;
DriftJob *drift_job_new(void);
void drift_job_free(DriftJob *);
void drift_job_cancel(const DriftJob *);
bool drift_job_cancelled(const DriftJob *);
uint32_t drift_job_progress(const DriftJob *);
uint32_t drift_extend(const DriftJob *, const float *src, uint32_t n, float *out, uint32_t len, const DriftMark *, uint32_t count, DriftPlan);
#endif
