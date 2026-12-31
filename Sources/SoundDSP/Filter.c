#include "SoundDSP.h"
#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>

typedef struct { double b0,b1,b2,a1,a2,z1[2],z2[2]; } Section;
struct HeadyFilter {
    double rate, current[5], scale;
    _Atomic float target[5];
    _Atomic bool invalid;
    Section sections[5];
};

HeadyFilter *HeadyCreate(double rate) {
    if (!(rate >= 32000 && rate <= 192000)) return NULL;
    HeadyFilter *eq = calloc(1,sizeof(HeadyFilter));
    if (eq) {
        eq->rate = rate;
        eq->scale = 1;
        for (int i=0;i<5;i++) eq->sections[i].b0 = 1;
    }
    return eq;
}
void HeadyDestroy(HeadyFilter *eq) { free(eq); }
void HeadyGains(HeadyFilter *eq, const float *db) {
    for (int i=0;i<5;i++) atomic_store(&eq->target[i], fminf(9,fmaxf(-9,db[i])));
}
bool HeadyInvalidFormat(HeadyFilter *eq) { return atomic_load(&eq->invalid); }

// Five peaking biquads, transposed direct form II. Only the I/O thread touches filter history.
static void update(HeadyFilter *eq) {
    const double hz[] = {80, 250, 1000, 4000, 12000};
    double peak = 0;
    bool changed = false;
    for (int i=0;i<5;i++) {
        double diff = atomic_load_explicit(&eq->target[i], memory_order_relaxed) - eq->current[i];
        if (diff != 0) {
            changed = true;
            eq->current[i] += fmin(0.5,fmax(-0.5,diff));
            double A = pow(10,eq->current[i]/40);
            double w = 2*M_PI*hz[i]/eq->rate, a = sin(w)/(2*0.9), d = 1+a/A;
            Section *s = &eq->sections[i];
            s->b0 = (1+a*A)/d;
            s->b1 = s->a1 = -2*cos(w)/d;
            s->b2 = (1-a*A)/d;
            s->a2 = (1-a/A)/d;
        }
        peak = fmax(peak, eq->current[i]);
    }
    if (changed) eq->scale = pow(10,-peak/20);
}

typedef struct { float *samples[2]; unsigned stride, frames; } Stereo;
static bool stereo(const AudioBufferList *list, Stereo *view, bool last) {
    if (!list || !list->mNumberBuffers) return false;
    unsigned i = last ? list->mNumberBuffers-1 : 0;
    const AudioBuffer *b = list->mBuffers+i;
    if (!b->mData) return false;
    if (b->mNumberChannels == 2) {
        view->stride = 2;
        view->samples[0] = b->mData;
        view->samples[1] = view->samples[0]+1;
    } else if (b->mNumberChannels == 1 && list->mNumberBuffers >= 2) {
        if (last) b--;
        if (b[0].mNumberChannels != 1 || b[1].mNumberChannels != 1 ||
            !b[0].mData || !b[1].mData || b[0].mDataByteSize != b[1].mDataByteSize) return false;
        view->stride = 1;
        view->samples[0] = b[0].mData;
        view->samples[1] = b[1].mData;
    } else return false;
    view->frames = b->mDataByteSize/(sizeof(float)*view->stride);
    return true;
}

OSStatus HeadyRender(AudioObjectID device, const AudioTimeStamp *now,
                     const AudioBufferList *in, const AudioTimeStamp *inputTime,
                     AudioBufferList *out, const AudioTimeStamp *outputTime, void *context) {
    HeadyFilter *eq = context;
    Stereo input, output;
    // The tap is appended after the physical device's input streams.
    if (!stereo(in,&input,true) || !stereo(out,&output,false) || input.frames != output.frames) {
        atomic_store(&eq->invalid,true);
        return noErr;
    }
    update(eq);
    for (unsigned frame=0;frame<input.frames;frame++) {
        for (unsigned c=0;c<2;c++) {
            double x = input.samples[c][frame*input.stride] * eq->scale;
            for (int i=0;i<5;i++) {
                Section *s = &eq->sections[i];
                double y = x*s->b0 + s->z1[c];
                s->z1[c] = x*s->b1 - y*s->a1 + s->z2[c];
                s->z2[c] = x*s->b2 - y*s->a2;
                x = y;
            }
            output.samples[c][frame*output.stride] = fmin(1,fmax(-1,x));
        }
    }
    return noErr;
}
