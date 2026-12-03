#ifndef SOUNDSCOPE_IPC_H
#define SOUNDSCOPE_IPC_H

#include <stdint.h>

#ifdef __cplusplus
#include <atomic>
#define SS_ATOMIC_U64 std::atomic<uint64_t>
#define SS_ATOMIC_U32 std::atomic<uint32_t>
#else
#include <stdatomic.h>
#define SS_ATOMIC_U64 _Atomic uint64_t
#define SS_ATOMIC_U32 _Atomic uint32_t
#endif

#define SOUNDSCOPE_SHM_NAME "/soundscope_ipc_v1"
#define SOUNDSCOPE_IPC_MAGIC 0x53534350u /* 'SSCP' */
#define SOUNDSCOPE_IPC_VERSION 1u
#define SOUNDSCOPE_MAX_CHANNELS 8
#define SOUNDSCOPE_RING_CAPACITY 16384
#define SOUNDSCOPE_RING_MASK (SOUNDSCOPE_RING_CAPACITY - 1)

typedef struct {
    SS_ATOMIC_U64 writeCount;
    SS_ATOMIC_U64 lastWriteMs;
    SS_ATOMIC_U32 sampleRate;
    SS_ATOMIC_U32 active;
    float left[SOUNDSCOPE_RING_CAPACITY];
    float right[SOUNDSCOPE_RING_CAPACITY];
} SoundScopeChannelSlot;

typedef struct {
    uint32_t magic;
    uint32_t version;
    SoundScopeChannelSlot slots[SOUNDSCOPE_MAX_CHANNELS];
} SoundScopeSharedMemory;

#ifdef __cplusplus
extern "C" {
#endif

SoundScopeSharedMemory *soundscope_ipc_open(void);
void soundscope_ipc_close(SoundScopeSharedMemory *shm);
uint64_t soundscope_ipc_now_ms(void);
uint64_t soundscope_ipc_slot_write_count(const SoundScopeChannelSlot *slot);
uint64_t soundscope_ipc_slot_last_ms(const SoundScopeChannelSlot *slot);
uint32_t soundscope_ipc_slot_sample_rate(const SoundScopeChannelSlot *slot);
const SoundScopeChannelSlot *soundscope_ipc_get_slot(const SoundScopeSharedMemory *shm, uint32_t index);
SoundScopeChannelSlot *soundscope_ipc_get_slot_mut(SoundScopeSharedMemory *shm, uint32_t index);
int soundscope_ipc_slot_is_live(const SoundScopeChannelSlot *slot, uint64_t staleMs);

void soundscope_ipc_slot_push(
    SoundScopeChannelSlot *slot,
    const float *left,
    const float *right,
    uint32_t frames,
    uint32_t sampleRate
);

uint32_t soundscope_ipc_slot_read(
    const SoundScopeChannelSlot *slot,
    uint64_t *ioReadCount,
    float *outLeft,
    float *outRight,
    uint32_t maxFrames
);

#ifdef __cplusplus
}
#endif

#endif /* SOUNDSCOPE_IPC_H */
