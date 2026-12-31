#pragma once
#include <CoreAudio/CoreAudio.h>

typedef struct HeadyFilter HeadyFilter;
HeadyFilter *HeadyCreate(double sampleRate);
void HeadyDestroy(HeadyFilter *filter);
void HeadyGains(HeadyFilter *filter, const float *db);
bool HeadyInvalidFormat(HeadyFilter *filter);
OSStatus HeadyRender(AudioObjectID device, const AudioTimeStamp *now,
                     const AudioBufferList *in, const AudioTimeStamp *inputTime,
                     AudioBufferList *out, const AudioTimeStamp *outputTime, void *context);
