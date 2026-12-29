#pragma once
#ifdef __cplusplus
extern "C" {
#endif
// One instance per engine. Only the leader renders the shared bus.
typedef struct SproutGlue SproutGlue;
SproutGlue *glue_create(void);
void glue_destroy(SproutGlue *);
void glue_reset(SproutGlue *);
void glue_delta(SproutGlue *,float l,float r,float target,float attackScale,float strength,float *dl,float *dr);
#ifdef __cplusplus
}
#endif
