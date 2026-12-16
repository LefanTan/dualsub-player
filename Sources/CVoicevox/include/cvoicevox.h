// Minimal runtime binding to VOICEVOX CORE 0.17 (libvoicevox_core.dylib is dlopen'ed; nothing is linked).
#pragma once
#include <stddef.h>
#include <stdint.h>

/// Loads the core and ONNX Runtime, opens the Open JTalk dictionary and creates the synthesizer.
/// Returns 0 on success; on failure writes a message into `err`.
int vv_init(const char *core_dylib, const char *onnxruntime_dylib, const char *dict_dir, char *err, size_t errlen);
/// Loads a voice model (.vvm). Returns 0 on success.
int vv_load_model(const char *vvm_path, char *err, size_t errlen);
/// Text → AudioQuery JSON (free with vv_free_json).
int vv_audio_query(const char *text, uint32_t style, char **out_json, char *err, size_t errlen);
/// AudioQuery JSON → WAV bytes (free with vv_free_wav).
int vv_synthesis(const char *json, uint32_t style, uint8_t **out_wav, size_t *out_len, char *err, size_t errlen);
void vv_free_json(char *json);
void vv_free_wav(uint8_t *wav);
