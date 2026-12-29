#pragma once
// History contains decisions, never audio pointers. Slot edits and pool
// transfers cannot leave a dangling reader here.
typedef struct {
    unsigned char effect,count,depth;
    unsigned seed;
} MaterialCell;
typedef struct {
    int started,locked;
    unsigned bar,seed;
    int64_t leaveUntil,replyUntil;
    int call;
    MaterialCell notes[2][64];
} MaterialForm;
