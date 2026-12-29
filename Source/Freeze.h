#pragma once
#ifdef __cplusplus
extern "C" {
#endif
// +4 dB on the mixed Glitch/Freeze return, after the echo and room sends.
// The activity detector and the two sends still see the original wet level.
#define SPROUT_ONWARD_RETURN 1.58489319246f
typedef struct Freeze Freeze;
Freeze* freeze_new(void);
void freeze_free(Freeze*);
void freeze_reset(Freeze*);
float freeze_dry(Freeze*);
void freeze_controls(Freeze*,const int* controls);
void freeze_run(Freeze*,float l,float r,int glitch,int freeze,int compare,int bpm10,float* a,float* b);
int cuts_stage(const Freeze*);
int cuts_count(const Freeze*);
int freeze_stage(const Freeze*);
int freeze_meter(const Freeze*);
#ifdef __cplusplus
}
#endif
