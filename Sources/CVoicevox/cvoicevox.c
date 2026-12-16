#include "cvoicevox.h"
#include <dlfcn.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>

// Types mirrored from voicevox_core.h (0.17.1).
typedef int32_t Result;
typedef struct { const char *filename; } LoadOrtOptions;
typedef struct { int32_t acceleration_mode; uint16_t cpu_num_threads; } InitOptions;
typedef struct { int32_t on_existing; } LoadModelOptions;
typedef struct { bool enable_interrogative_upspeak; } SynthOptions;

static Result (*p_ort_load_once)(LoadOrtOptions, const void **);
static Result (*p_jtalk_new)(const char *, void **);
static Result (*p_synth_new)(const void *, const void *, InitOptions, void **);
static Result (*p_model_open)(const char *, void **);
static Result (*p_load_model)(const void *, const void *, LoadModelOptions);
static void (*p_model_delete)(void *);
static Result (*p_query)(const void *, const char *, uint32_t, char **);
static Result (*p_synthesis)(const void *, const char *, uint32_t, SynthOptions, uintptr_t *, uint8_t **);
static void (*p_json_free)(char *);
static void (*p_wav_free)(uint8_t *);
static const char *(*p_msg)(Result);

static void *synth = NULL;

static int fail(char *err, size_t n, const char *what, Result r) {
    snprintf(err, n, "%s failed: %s", what, p_msg ? p_msg(r) : "unknown error");
    return r ? r : -1;
}

#define SYM(var, name) do { *(void **)(&var) = dlsym(h, name); if (!var) { snprintf(err, errlen, "missing symbol %s", name); return -1; } } while (0)

int vv_init(const char *core, const char *ort, const char *dict, char *err, size_t errlen) {
    if (synth) return 0;
    void *h = dlopen(core, RTLD_NOW | RTLD_LOCAL);
    if (!h) { snprintf(err, errlen, "dlopen: %s", dlerror()); return -1; }
    SYM(p_ort_load_once, "voicevox_onnxruntime_load_once");
    SYM(p_jtalk_new, "voicevox_open_jtalk_rc_new");
    SYM(p_synth_new, "voicevox_synthesizer_new");
    SYM(p_model_open, "voicevox_voice_model_file_open");
    SYM(p_load_model, "voicevox_synthesizer_load_voice_model");
    SYM(p_model_delete, "voicevox_voice_model_file_delete");
    SYM(p_query, "voicevox_synthesizer_create_audio_query");
    SYM(p_synthesis, "voicevox_synthesizer_synthesis");
    SYM(p_json_free, "voicevox_string_free");
    SYM(p_wav_free, "voicevox_bytes_free");
    SYM(p_msg, "voicevox_error_result_to_message");
    const void *rt = NULL; void *jt = NULL;
    Result r = p_ort_load_once((LoadOrtOptions){ ort }, &rt);
    if (r) return fail(err, errlen, "ONNX Runtime", r);
    r = p_jtalk_new(dict, &jt);
    if (r) return fail(err, errlen, "Open JTalk dictionary", r);
    r = p_synth_new(rt, jt, (InitOptions){ 0, 0 }, &synth);
    if (r) { synth = NULL; return fail(err, errlen, "synthesizer", r); }
    return 0;
}

int vv_load_model(const char *path, char *err, size_t errlen) {
    if (!synth) { snprintf(err, errlen, "not initialized"); return -1; }
    void *m = NULL;
    Result r = p_model_open(path, &m);
    if (r) return fail(err, errlen, "open voice model", r);
    r = p_load_model(synth, m, (LoadModelOptions){ 2 /* skip if loaded */ });
    p_model_delete(m);
    return r ? fail(err, errlen, "load voice model", r) : 0;
}

int vv_audio_query(const char *text, uint32_t style, char **out, char *err, size_t errlen) {
    if (!synth) { snprintf(err, errlen, "not initialized"); return -1; }
    Result r = p_query(synth, text, style, out);
    return r ? fail(err, errlen, "audio query", r) : 0;
}

int vv_synthesis(const char *json, uint32_t style, uint8_t **wav, size_t *len, char *err, size_t errlen) {
    if (!synth) { snprintf(err, errlen, "not initialized"); return -1; }
    uintptr_t n = 0;
    Result r = p_synthesis(synth, json, style, (SynthOptions){ true }, &n, wav);
    *len = (size_t)n;
    return r ? fail(err, errlen, "synthesis", r) : 0;
}

void vv_free_json(char *j) { if (p_json_free && j) p_json_free(j); }
void vv_free_wav(uint8_t *w) { if (p_wav_free && w) p_wav_free(w); }
