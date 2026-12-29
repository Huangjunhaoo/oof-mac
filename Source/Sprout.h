#pragma once
#include <stdint.h>
typedef struct DSP DSP;
// Headphone-only input path. Not part of a DSP or a saved take.
typedef struct InputCueBuffer InputCueBuffer;
InputCueBuffer *sprout_cue_new(double rate,int channel);
void sprout_cue_free(InputCueBuffer*);
void sprout_cue_level(InputCueBuffer*,int percent,int master);
void sprout_cue_gain(InputCueBuffer*,int db);
void sprout_cue_select(InputCueBuffer*,int channel);
void sprout_cue_reset_pick(InputCueBuffer*,int channel);
int sprout_cue_pick(InputCueBuffer*,const void*audioBufferList,unsigned offset,unsigned frames,int warming);
int sprout_cue_rejected(InputCueBuffer*);
int sprout_cue_channel(InputCueBuffer*);
float sprout_cue_peak(InputCueBuffer*);
unsigned sprout_cue_ticks(InputCueBuffer*);
void sprout_cue_input(InputCueBuffer*,const void*audioBufferList,unsigned frames);
void sprout_cue_output(InputCueBuffer*,float*output,unsigned frames);
DSP *sprout_new(void);
void sprout_print_tempo(DSP*,int bpm10);
// Loader only. 0 = untouched, 1 = low shelf, 2 = high shelf.
int sprout_focus_analyze(DSP*,const float*,const float*,int frames,double sr);
void sprout_focus_enable(DSP*,int enabled);
// Live microphone slices are scheduled by absolute transport step.
// Clock times use mach_absolute_time in seconds, including queue lead.
typedef struct { double host; double stepSeconds; int64_t tick; int bar; unsigned epoch; } LiveClock;
LiveClock sprout_live_clock(DSP*);
void sprout_live_level(DSP*,int percent);
int sprout_live_push(DSP*,unsigned epoch,int64_t targetTick,const float *mono,int frames,double rate);
int sprout_live_hits(DSP*);
// One-bar voice layers. Input passes are opaque identities from the microphone
// controller. An accepted slice persists independently of the live fader.
int sprout_dub_push(DSP*,unsigned epoch,int64_t targetTick,const float *mono,int frames,double rate,unsigned pass,int level);
int sprout_dub_layers(DSP*);
// Up to four passes per group. The first accepted clip assigns a pass,
// and all further clips with its pass ID stay together. Group 0 = main,
// 1 = detail. A full target falls back to the other available group.
void sprout_dub_target(DSP*,int group);
int sprout_dub_group_layers(DSP*,int group);
int sprout_dub_last_group(DSP*); // -1 if empty
// Selected takes only. Begin with a new nonzero pass before submitting its
// clips. Finish after the worker drains, even on cancellation. Only a
// committed, audible take changes the selected position. Slots are 0...3.
int sprout_dub_begin(DSP*,unsigned pass,int group,int slot);
int sprout_dub_finish(DSP*,unsigned pass,int commit); // 1 if published
int sprout_dub_mask(DSP*,int group); // occupied positions, low four bits
int sprout_dub_restore_mask(DSP*,int group); // one prior version per square
int sprout_dub_undo_slot(DSP*,int group,int slot); // 0 no-op, 1 removed, 2 restored
// Long-press monitoring. Preview copies one material layer in onset order.
// Publish transfers ownership to the running DSP. NULL releases the monitor.
// A stopped preview is rendered separately and freed by the caller.
typedef struct DubPreview DubPreview;
DubPreview *sprout_dub_preview(DSP*,int group,int slot);
void sprout_preview_publish(DSP*,DubPreview*);
void sprout_preview_mono(DubPreview*,float*dst,int frames);
void sprout_preview_release(DubPreview*);
void sprout_preview_free(DubPreview*);
int sprout_dub_last_slot(DSP*); // in last_group, -1 if empty
int sprout_dub_can_restore(DSP*); // undo will restore a replaced pass
void sprout_dub_levels(DSP*,int mainPercent,int detailPercent);
int sprout_dub_file(DSP*,int phase,int bar,const float *mono,int frames,unsigned pass,int level);
// Only with both devices stopped and their mic workers joined.
void sprout_dub_move(DSP *from,DSP *to);
void sprout_dub_undo(DSP*);
void sprout_dub_clear(DSP*);
// Control worker only. Serialize with all other dub edits. Playback may
// continue during size/write. Read only into a new, prepared, empty DSP
// before publishing it to audio. Discard that DSP on failure.
int sprout_dub_archive_size(DSP*);
int sprout_dub_archive_write(DSP*,void *bytes,int length);
int sprout_dub_archive_read(DSP*,const void *bytes,int length);
// Timbre bank. Samples are chosen by the existing performance, never a
// microphone timestamp. Pass 0 replaces the transient preview only.
// One mono slice, up to 3 seconds. Sustained hits play up to two BPM beats.
int sprout_material(DSP*,const float *mono,int frames,double rate,unsigned pass);
void sprout_material_mix(DSP*,int percent,int solo);
// Pause only the eight material layers. Mix is shared with U.
void sprout_material_playback(DSP*,int enabled);
int sprout_material_hits(DSP*);
// 0 original, 1 adaptive, 2 accent-focused. Old manual (3) maps to 1.
void sprout_material_style(DSP*,int style);
// Shared density for the current pattern, independent of mix. 100 = full.
void sprout_material_density(DSP*,int percent);
// Per-onset reverse, rolls and speed sweeps. 0 keeps the original playback.
void sprout_material_variation(DSP*,int percent);
// Per hit: pan, chorus, vibrato and doubler, alone or in combination.
// Higher settings increase depth and the chance of stacking. Zero is dry.
void sprout_material_spread(DSP*,int percent);
// Dry layers by visible position: 0...3 main, 4...7 detail. Applies to future hits.
void sprout_material_exclude(DSP*,int mask);
// 0 body, 1 short, 2 bright, 3 sustained. Last is -1 before the first hit.
int sprout_material_count(DSP*,int role);
int sprout_material_last(DSP*);
// A sustained reader can remain active under a later short attack.
int sprout_material_holding(DSP*);
// Most recent monitor samples, 48kHz mono. endHost is end-exclusive.
int sprout_live_reference(DSP*,float *out,int capacity,double *endHost);

// Independent phrase track. Copy PCM on one control thread. The audio
// thread takes a new recording or a fresh enable at A's next bar line.
// Mono may pass the same pointer twice. Controls are 0..100%, except phrase volume 0..200%.
int sprout_loop_load(DSP*,const float*left,const float*right,int frames,double rate,int bars);
enum { PhraseMaxTrim=100 };
int sprout_loop_load_gain(DSP*,const float*left,const float*right,int frames,double rate,int bars,float playbackGain);
// Source and destination remain in the original sample's frame domain.
// joinFrames is a one-time late-entry allowance in the 48 kHz render clock.
int sprout_loop_load_timed(DSP*,const float*left,const float*right,int frames,double rate,int bars,float playbackGain,
                           const int *source,const int *target,int count,int joinFrames);
void sprout_loop_clear(DSP*);
void sprout_loop_controls(DSP*,int enabled,int level,int density,int shuffle,int evolution);
void sprout_loop_mix_controls(DSP*,int enabled,int level,int volume,int density,int shuffle,int evolution);
enum { LoopNormal, LoopSeven, LoopThree, LoopGlitch8, LoopGlitch6 };
void sprout_loop_playback(DSP*,int enabled,int level,int volume,int density,int shuffle,int evolution,int mode);
int sprout_loop_pending(DSP*);
float sprout_loop_phase(DSP*); // fraction of all recorded bars
// Presentation-time source readout, in fractions of the original take.
// -1 requests the latest rendered frame. No sample pointers cross threads.
typedef struct {float start,end,position,phase,second;int active,dual;} SproutLoopCursor;
int sprout_loop_cursor(DSP*,int64_t frame,SproutLoopCursor*);

// Independent of the eight timbre layers. Publishing transfers ownership.
typedef struct Unison Unison;
Unison* sprout_unison_new(int bars);
void sprout_unison_free(Unison*);
int sprout_unison_event(Unison*,double phase);
// Optional sub-step position in the take, distinct from the legacy score.
int sprout_unison_timing(Unison*,double performedPhase);
// Single, clean kit strikes for the replies. No A/B audio bus enters U.
int sprout_unison_color(Unison*,int lane,const float*,const float*,int frames,double rate,float color,float force);
void sprout_unison_follow(DSP*,int amount);
int sprout_unison_part(Unison*,int voice,const float*,const float*,int frames,double rate,float gain);
// Optional B donor for that same event. Pair weights are used only on A+B.
int sprout_unison_backing(Unison*,const float*,const float*,int frames,double rate,float gain,float a,float b);
// Reuse an owned stereo donor from another hit on the same deck.
int sprout_unison_reuse(Unison*,int part,int source,float gain,float a,float b);
void sprout_unison_publish(DSP*,Unison*);
void sprout_unison_mode(DSP*,int mode);
int sprout_unison_waiting(DSP*);
unsigned sprout_unison_token(DSP*);
int sprout_unison_hits(DSP*);
double sprout_unison_phase(DSP*,double host);
void sprout_free(DSP*);
int sprout_add(DSP*, const float*, const float*, int, double, int);
void sprout_prepare(DSP*);
// A pending metre is installed by the renderer at the next bar line.
// While stopped the caller can install it immediately.
enum { MeterActive=44, MeterRequest=45, TakeSteps=46, CookHits=47, CookSource=48, CookMax=384, FreeSteps=64 };
void sprout_meter(DSP*,int signature,int running);
// Before prepare, register the explicit signatures indexed by BarChoice.
// A sequence contains 2...8 six-bit IDs, first measure in the low bits.
void sprout_meter_book(DSP*,const int* codes,int count);
void sprout_meter_sequence(DSP*,uint64_t pattern,int running);
int sprout_meter_position(DSP*);
int sprout_meter_pending(DSP*);
int sprout_meter_count(DSP*);
void sprout_source_unit(DSP*,int unit);
int sprout_phrase(DSP*,int bars,int count,const float* position,const float* velocity);

// Before prepare. The voice buffer is copied and never referenced by the renderer.
int sprout_timing(DSP*,int frames48,int tempo10);
int sprout_speech(DSP*,const float*l,const float*r,int frames,double rate);

// Install a local performance's measured timing and level, before rendering.
int sprout_profile(DSP*,int slot,int n,const float* late,const float* gain);
// Built-in bar-relative articulations. Local, free-running profiles keep
// the independent clock above, including odd custom lengths.
int sprout_style(DSP*,int slot,int period,int n,const float* late,const float* gain,const float* tint);
// Stable control numbers for the shared panel and master room.
enum { PedalKey=67, PedalSlots=45, RoomKey=PedalKey+PedalSlots };
// User-facing FX controls. All ranges are clamped by sprout_set.
enum { FXLow=113, FXMid, FXHigh, FXSmart, FXEchoLevel, FXFeedback, FXDivision, FXEchoTone,
       FXSpaceLevel, FXOpen, FXDistance, FXSpaceTone, FXThinDepth, FXThinRise,
       FXReplyLevel, FXReplyDensity, FXReplyShift, FXMorphAmount, FXVoice, FXDrum,
       FXRoomWidth, FXRoomTone, FXAttack, FXStrength, FXLast=FXStrength };
// Per-effect track assignment on the primary core. Values are track masks.
enum { RouteA=1, RouteB=2, RouteBoth=3 };
enum { RouteThin=137, RouteReply, RouteUnison, RouteMorph, RouteOnward,
       RouteEcho, RouteSpace, RouteRoom, RouteEQ, RouteGlue, RouteLast=RouteGlue };
// Appended after the route masks to keep previous projects compatible.
enum { FXModRate=147, FXModDepth, FXSpaceMode, FXSpaceColor, FXSpaceColorType, FXEchoColor, FXEchoColorType,
       FXResMode, FXResRoot, FXResScale, FXResDensity, FXResRange, FXResDivision, FXResColor,
       FXResLevel, RouteResonate, ResonateGate, FXResOctave, ControlLast=FXResOctave };
int sprout_fx_default(int key);
int sprout_pedal_default(int index);
void sprout_pedal(DSP*, const int* controls, int count);
// Old presets use only bits 0..30. The four two-bit phrase roles live
// above the low word. Bits 40..43 select the expanded phrasing independently
// in each region, so older saved turns keep their exact articulation.
// Bits 44..46 store a cycle's starting phase in bars (trade, Sanders,
// Alice) or eighths (John), so Q, projects and previews agree.
static const uint64_t PerformanceMask=UINT64_C(0x7fff7fffffff);
enum { JazzSwing=24, JazzBop, JazzBrush, JazzTrade, JazzSanders, JazzJohn, JazzAlice };
static inline int spiritual_style(int slot){return slot>=JazzSanders && slot<=JazzAlice;}
static inline int jazz_style(int slot){return slot>=JazzSwing && slot<=JazzAlice;}
uint64_t sprout_performance(DSP*);
void sprout_set_performance(DSP*,uint64_t);
// Capture a number-key gesture independently of the temporary panel display.
void sprout_fill_preset(DSP*,int level,int density,int pattern);
// Publish the entire Z tone in one callback-safe change, independent of its gate.
void sprout_resonate_preset(DSP*,int slot,const int* values,int count);
void sprout_set(DSP*,int,int);
int sprout_get(DSP*,int);
// Pair only while stopped. A borrows B until detached (B = NULL).
// Keep both cores alive and call reset/run on A. Only A owns the output,
// live inputs, effects and take. Each fader is pre-effects and defaults to 100.
void sprout_pair(DSP *a,DSP *b);
// Pitch follows A by default. Tape and tempo always follow A.
// Meter is independent by default. Send each core its target signature
// before linking. Linked changes and realignment occur on A's downbeat.
// Integer units per local sixteenth. A quarter note has 120 units,
// so 0.75, 1.25 and 1.5 ratios never require a rounded master BPM.
enum { DeckNormalTicks=30 };
void sprout_deck_ticks(DSP*,int ticks);
// Momentary local speed. Zero releases onto the original grid.
void sprout_deck_hold(DSP*,int ticks);
void sprout_pitch_link(DSP *leader,int linked);
void sprout_meter_link(DSP *leader,int linked);
void sprout_track_gain(DSP*,int percent);
// Per-track low cut (HP) and high cut (LP), both 0..1000. Shared Q 0..100.
void sprout_dj_dual(DSP*,int lowCut,int highCut,int q);
int sprout_dj_low(const DSP*);
int sprout_dj_high(const DSP*);
// Extra linear gain for overlapping peaks, applied once to the cascade.
float sprout_dj_trim(int lowCut,int highCut,int q);
// Legacy signed sweep sets one cut and clears the other. The getter
// returns -LP or +HP for a single cut, zero for dry or dual operation.
void sprout_dj_set(DSP*,int sweep,int q);
int sprout_dj_sweep(const DSP*);
int sprout_dj_resonance(const DSP*);
float sprout_dj_hz(int sweep);
float sprout_dj_q(int q);
// One atomic update per parametric node. Gain in tenths of a dB, Q in hundredths.
void sprout_eq_set(DSP*,int band,int hz,int gain10,int q100);
int sprout_eq_read(const DSP*,int band,int parameter); // 0 hz, 1 gain, 2 Q
void sprout_boom_set(DSP*,int amount);
int sprout_boom_get(const DSP*);
// Shared master bus. 0..1 dial travel, default zero, dry path retained.
void sprout_glue(DSP*,float amount);
// One bit per sixteenth, least significant bit first. Nonzero preview
// shows the first bar even if the preceding playback ended mid-phrase.
uint64_t sprout_accent_marks(DSP*,int preview);
void sprout_reset(DSP*);
void sprout_run(DSP*,int,float*,float*);
// Last complete take. Copy is interleaved Float32, stereo, 48 kHz.
int sprout_saved_frames(DSP*);
int sprout_copy(DSP*,float*,int);
typedef struct Device Device;
Device *sprout_open(DSP*);
// Standalone, bounded alignment signal. Never mixed with a playing deck.
Device *sprout_probe_open(const float *mono,int frames);
void sprout_close(Device*);
int64_t sprout_presented_frame(Device*);
// Mach host time paired with the preceding frame query, zero in a gap.
uint64_t sprout_presented_host(Device*);
// Poll on the owning thread. A missing playback timestamp is not a failure.
int sprout_output_failed(Device*);
// A single, coherent step at an absolute sample position since reset.
// All fields refer to the same track and the same rendered sixteenth.
typedef struct {
    int64_t frame,tick,nextBarFrame;  // absolute render frame at the next bar if tempo stays fixed
    double stepFrames,frameOffset;
    int64_t gridTick;
    int ticks,borrowed;
    uint64_t plan,accentPhase,seed;
    int pulse,clip,signature,bar,cycle,position,count,origin,barOffset,prior,source;
    int64_t unisonFrame; // start of this step on the selected bar clock
    int thin; // active S depth at presentation time
    int fillStage,fillLeft; // G state and remaining cells at this audible step
    unsigned styleMeasure; // completed local measures when this bar began
    unsigned unisonToken; // which U press reached the presentation cursor
    int unisonBar,unisonStep; // actual position in the U take, -1 when inactive
    int turn; // 1...4 in a developing loop, zero when inactive
    int turnStep,turnLength; // zero-based sixteenth within a complete loop / meter plan
} SproutCursor;
int sprout_cursor(DSP*,int64_t frame,SproutCursor*);
int sprout_cursor_pending(DSP*,uint64_t plan);
uint64_t sprout_cursor_accents(DSP*,const SproutCursor*);
void sprout_set_origin(DSP*,int clip,int running);
int sprout_active_origin(DSP*);

// Shared read-only filters are prepared once on the loading queue.
typedef struct RoomIR RoomIR;
RoomIR* sprout_ir_new(const float*al,const float*ar,int na,const float*bl,const float*br,int nb);
void sprout_ir_free(RoomIR*ir);
int sprout_room(DSP*d,const RoomIR*ir);
