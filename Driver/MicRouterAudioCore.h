/*
 * MicRouterAudioCore.h
 *
 * Shared 48 kHz clock and timestamp-addressed PCM storage for each MicRouter
 * virtual microphone.
 *
 * The ring/clock design follows the MIT-licensed CamMicLink Microphone
 * driver by Oscar Zhou (see NOTICE.md); this file is an independent
 * adaptation for MicRouter's independent virtual microphones.
 */
#ifndef MICROUTER_AUDIO_CORE_H
#define MICROUTER_AUDIO_CORE_H

#include <stdint.h>

#define MR_SAMPLE_RATE          48000.0
#define MR_CHANNELS             2u
#define MR_PERIOD_FRAMES        512u
#define MR_ROUTES               2u
#define MR_RING_FRAMES          65536u
#define MR_MAX_IO_FRAMES        8192u

// Initialize once before IO. Routes are zero-based. Start/stop apply to writers only.
void     MRInitialize(void);
int      MRStartIO(uint32_t route, uint32_t client);
int      MRWriterRunning(uint32_t route);
void     MRStopIO(uint32_t route, uint32_t client);
void     MRGetZeroTimeStamp(double *sampleTime, uint64_t *hostTime, uint64_t *seed);
void     MRRead(uint32_t route, float *dst, uint32_t frames, double sampleTime);
void     MRWrite(uint32_t route, const float *src, uint32_t frames, double sampleTime,
                 uint32_t client);

#endif /* MICROUTER_AUDIO_CORE_H */
