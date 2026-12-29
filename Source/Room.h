#pragma once
#include "Sprout.h"
typedef struct Room Room;
Room* room_create(const RoomIR*ir);
void room_dispose(Room*r);
void room_reset(Room*r);
void room_process(Room*r,float inL,float inR,float closeSend,float farSend,float*outL,float*outR);
