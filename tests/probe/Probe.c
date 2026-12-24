// Test unit for the sidechain (v56), never shipped: an Audio Unit v2 effect with TWO input busses. It turns its main input down to a
// tenth while its second input is louder than 0.05, and, like Mantra Resonance v12, it calls the second input's callback without
// looking whether there is one: a host that sets none dies. Subtype 'SdSt' takes stereo on the second input, 'SdMo' mono only.
#include <AudioToolbox/AudioToolbox.h>
#include <CoreFoundation/CoreFoundation.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#define MAXF 8192
typedef struct {
    AudioComponentPlugInInterface api; AudioComponentInstance me; AudioComponentDescription desc;
    AudioStreamBasicDescription in[2], out; AURenderCallbackStruct cb[2]; UInt32 maxf; Boolean on; float key[2][MAXF];
} Probe;
static AudioStreamBasicDescription fmt(double r, UInt32 ch) {
    AudioStreamBasicDescription f = {r, kAudioFormatLinearPCM, kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved, 4, 1, 4, ch, 32, 0}; return f;
}
static OSStatus openIt(void *s, AudioComponentInstance i) {
    Probe *p = s; p->me = i; AudioComponentGetDescription(AudioComponentInstanceGetComponent(i), &p->desc);
    p->in[0] = p->out = fmt(44100, 2); p->in[1] = fmt(44100, p->desc.componentSubType == 'SdMo' ? 1 : 2); p->maxf = 1156; return noErr;
}
static OSStatus closeIt(void *s) { free(s); return noErr; }
static OSStatus init(void *s) {
    Probe *p = s;
    if (p->in[0].mSampleRate != p->out.mSampleRate || p->in[1].mSampleRate != p->out.mSampleRate) return kAudioUnitErr_FormatNotSupported;
    p->on = 1; return noErr;
}
static OSStatus uninit(void *s) { ((Probe *)s)->on = 0; return noErr; }
static OSStatus reset(void *s, AudioUnitScope sc, AudioUnitElement e) { return noErr; }
static OSStatus info(void *s, AudioUnitPropertyID id, AudioUnitScope sc, AudioUnitElement e, UInt32 *size, Boolean *wr) {
    UInt32 z = 0; Boolean w = 0;
    switch (id) {
    case kAudioUnitProperty_StreamFormat: z = sizeof(AudioStreamBasicDescription); w = 1; if (e > (sc == kAudioUnitScope_Input ? 1 : 0)) return kAudioUnitErr_InvalidElement; break;
    case kAudioUnitProperty_ElementCount: z = 4; break;
    case kAudioUnitProperty_MaximumFramesPerSlice: z = 4; w = 1; break;
    case kAudioUnitProperty_Latency: case kAudioUnitProperty_TailTime: z = 8; break;
    case kAudioUnitProperty_LastRenderError: z = 4; break;
    case kAudioUnitProperty_ParameterList: z = 0; break;
    case kAudioUnitProperty_ClassInfo: z = sizeof(CFPropertyListRef); w = 1; break;
    case kAudioUnitProperty_SetRenderCallback: z = sizeof(AURenderCallbackStruct); w = 1; break;
    default: return kAudioUnitErr_InvalidProperty;
    }
    if (size) *size = z; if (wr) *wr = w; return noErr;
}
static void num(CFMutableDictionaryRef d, CFStringRef k, SInt32 v) { CFNumberRef n = CFNumberCreate(NULL, kCFNumberSInt32Type, &v); CFDictionarySetValue(d, k, n); CFRelease(n); }
static OSStatus get(void *s, AudioUnitPropertyID id, AudioUnitScope sc, AudioUnitElement e, void *o, UInt32 *size) {
    Probe *p = s; UInt32 z; OSStatus st = info(s, id, sc, e, &z, NULL);
    if (st) return st; if (!o) { *size = z; return noErr; } if (*size < z) return kAudioUnitErr_InvalidPropertyValue;
    *size = z;
    switch (id) {
    case kAudioUnitProperty_StreamFormat: *(AudioStreamBasicDescription *)o = sc == kAudioUnitScope_Input ? p->in[e] : p->out; break;
    case kAudioUnitProperty_ElementCount: *(UInt32 *)o = sc == kAudioUnitScope_Input ? 2 : 1; break;
    case kAudioUnitProperty_MaximumFramesPerSlice: *(UInt32 *)o = p->maxf; break;
    case kAudioUnitProperty_Latency: case kAudioUnitProperty_TailTime: *(Float64 *)o = 0; break;
    case kAudioUnitProperty_LastRenderError: *(OSStatus *)o = noErr; break;
    case kAudioUnitProperty_ClassInfo: {
        CFMutableDictionaryRef d = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        num(d, CFSTR("type"), p->desc.componentType); num(d, CFSTR("subtype"), p->desc.componentSubType); num(d, CFSTR("manufacturer"), p->desc.componentManufacturer);
        num(d, CFSTR("version"), 0); CFDictionarySetValue(d, CFSTR("name"), CFSTR("Untitled")); *(CFPropertyListRef *)o = d; break; }
    default: break;
    }
    return noErr;
}
static OSStatus set(void *s, AudioUnitPropertyID id, AudioUnitScope sc, AudioUnitElement e, const void *v, UInt32 size) {
    Probe *p = s; Boolean w; UInt32 z; OSStatus st = info(s, id, sc, e, &z, &w);
    if (st) return st; if (!w) return kAudioUnitErr_PropertyNotWritable;
    if (id == kAudioUnitProperty_StreamFormat) {
        if (p->on) return kAudioUnitErr_Initialized;
        const AudioStreamBasicDescription *f = v; UInt32 want = sc == kAudioUnitScope_Input && e == 1 && p->desc.componentSubType == 'SdMo' ? 1 : 2;
        if (f->mChannelsPerFrame != want || !(f->mFormatFlags & kAudioFormatFlagIsNonInterleaved)) return kAudioUnitErr_FormatNotSupported;
        if (sc == kAudioUnitScope_Input) p->in[e] = *f; else p->out = *f;
    } else if (id == kAudioUnitProperty_SetRenderCallback) { if (e > 1) return kAudioUnitErr_InvalidElement; p->cb[e] = *(const AURenderCallbackStruct *)v; }
    else if (id == kAudioUnitProperty_MaximumFramesPerSlice) p->maxf = *(const UInt32 *)v;
    return noErr;
}
static OSStatus listen(void *s, AudioUnitPropertyID id, AudioUnitPropertyListenerProc f, void *u) { return noErr; }
static OSStatus getp(void *s, AudioUnitParameterID id, AudioUnitScope sc, AudioUnitElement e, AudioUnitParameterValue *v) { return kAudioUnitErr_InvalidParameter; }
static OSStatus setp(void *s, AudioUnitParameterID id, AudioUnitScope sc, AudioUnitElement e, AudioUnitParameterValue v, UInt32 o) { return kAudioUnitErr_InvalidParameter; }
static OSStatus render(void *s, AudioUnitRenderActionFlags *fl, const AudioTimeStamp *ts, UInt32 bus, UInt32 n, AudioBufferList *io) {
    Probe *p = s; if (!p->on) return kAudioUnitErr_Uninitialized; if (n > p->maxf || n > MAXF) return kAudioUnitErr_TooManyFramesToProcess;
    AudioUnitRenderActionFlags f = 0; OSStatus st = p->cb[0].inputProc(p->cb[0].inputProcRefCon, &f, ts, 0, n, io);
    if (st) return st;
    struct { AudioBufferList l; AudioBuffer more; } k; UInt32 ch = p->in[1].mChannelsPerFrame; k.l.mNumberBuffers = ch;
    for (UInt32 c = 0; c < ch; c++) { AudioBuffer b = {1, n * 4, p->key[c]}; k.l.mBuffers[c] = b; }
    st = p->cb[1].inputProc(p->cb[1].inputProcRefCon, &f, ts, 1, n, &k.l);      // no look whether it is there: this is the test
    if (st) return st;
    float top = 0; for (UInt32 c = 0; c < ch; c++) { float *x = k.l.mBuffers[c].mData; for (UInt32 i = 0; i < n; i++) top = fmaxf(top, fabsf(x[i])); }
    if (top > 0.05f) for (UInt32 c = 0; c < io->mNumberBuffers; c++) { float *x = io->mBuffers[c].mData; for (UInt32 i = 0; i < n; i++) x[i] *= 0.1f; }
    return noErr;
}
static AudioComponentMethod look(SInt16 sel) {
    switch (sel) {
    case kAudioUnitInitializeSelect: return (AudioComponentMethod)init;
    case kAudioUnitUninitializeSelect: return (AudioComponentMethod)uninit;
    case kAudioUnitGetPropertyInfoSelect: return (AudioComponentMethod)info;
    case kAudioUnitGetPropertySelect: return (AudioComponentMethod)get;
    case kAudioUnitSetPropertySelect: return (AudioComponentMethod)set;
    case kAudioUnitAddPropertyListenerSelect: case kAudioUnitRemovePropertyListenerWithUserDataSelect: return (AudioComponentMethod)listen;
    case kAudioUnitGetParameterSelect: return (AudioComponentMethod)getp;
    case kAudioUnitSetParameterSelect: return (AudioComponentMethod)setp;
    case kAudioUnitResetSelect: return (AudioComponentMethod)reset;
    case kAudioUnitRenderSelect: return (AudioComponentMethod)render;
    default: return NULL;
    }
}
__attribute__((visibility("default"))) void *ProbeFactory(const AudioComponentDescription *d) {
    Probe *p = calloc(1, sizeof(Probe)); p->api.Open = openIt; p->api.Close = closeIt; p->api.Lookup = look; return p;
}
