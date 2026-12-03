#include "SoundScopeIPC.h"

#include <fcntl.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

uint64_t soundscope_ipc_now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000ull + (uint64_t)(ts.tv_nsec / 1000000ull);
}

SoundScopeSharedMemory *soundscope_ipc_open(void) {
    int fd = shm_open(SOUNDSCOPE_SHM_NAME, O_CREAT | O_RDWR, 0666);
    if (fd < 0) {
        return NULL;
    }

    size_t sz = sizeof(SoundScopeSharedMemory);
    struct stat st;
    if (fstat(fd, &st) == 0 && (size_t)st.st_size < sz) {
        if (ftruncate(fd, (off_t)sz) != 0) {
            close(fd);
            return NULL;
        }
    }

    void *ptr = mmap(NULL, sz, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    close(fd);
    if (ptr == MAP_FAILED) {
        return NULL;
    }

    SoundScopeSharedMemory *shm = (SoundScopeSharedMemory *)ptr;
    if (shm->magic != SOUNDSCOPE_IPC_MAGIC || shm->version != SOUNDSCOPE_IPC_VERSION) {
        memset(shm, 0, sz);
        shm->magic = SOUNDSCOPE_IPC_MAGIC;
        shm->version = SOUNDSCOPE_IPC_VERSION;
    }
    return shm;
}

void soundscope_ipc_close(SoundScopeSharedMemory *shm) {
    if (shm != NULL) {
        munmap(shm, sizeof(SoundScopeSharedMemory));
    }
}

uint64_t soundscope_ipc_slot_write_count(const SoundScopeChannelSlot *slot) {
    return atomic_load_explicit(&slot->writeCount, memory_order_acquire);
}

uint64_t soundscope_ipc_slot_last_ms(const SoundScopeChannelSlot *slot) {
    return atomic_load_explicit(&slot->lastWriteMs, memory_order_relaxed);
}

uint32_t soundscope_ipc_slot_sample_rate(const SoundScopeChannelSlot *slot) {
    return atomic_load_explicit(&slot->sampleRate, memory_order_relaxed);
}

const SoundScopeChannelSlot *soundscope_ipc_get_slot(const SoundScopeSharedMemory *shm, uint32_t index) {
    if (!shm || index >= SOUNDSCOPE_MAX_CHANNELS) return NULL;
    return &shm->slots[index];
}

SoundScopeChannelSlot *soundscope_ipc_get_slot_mut(SoundScopeSharedMemory *shm, uint32_t index) {
    if (!shm || index >= SOUNDSCOPE_MAX_CHANNELS) return NULL;
    return &shm->slots[index];
}

int soundscope_ipc_slot_is_live(const SoundScopeChannelSlot *slot, uint64_t staleMs) {
    if (!slot) return 0;
    uint64_t last = atomic_load_explicit(&slot->lastWriteMs, memory_order_relaxed);
    if (last == 0) return 0;
    uint64_t now = soundscope_ipc_now_ms();
    return (now >= last && (now - last) <= staleMs) ? 1 : 0;
}

void soundscope_ipc_slot_push(
    SoundScopeChannelSlot *slot,
    const float *left,
    const float *right,
    uint32_t frames,
    uint32_t sampleRate
) {
    if (!slot || !left || frames == 0) {
        return;
    }
    const float *r = right ? right : left;
    uint64_t w = atomic_load_explicit(&slot->writeCount, memory_order_relaxed);
    for (uint32_t i = 0; i < frames; ++i) {
        uint32_t idx = (uint32_t)((w + i) & SOUNDSCOPE_RING_MASK);
        slot->left[idx] = left[i];
        slot->right[idx] = r[i];
    }
    atomic_store_explicit(&slot->sampleRate, sampleRate, memory_order_relaxed);
    atomic_store_explicit(&slot->active, 1u, memory_order_relaxed);
    atomic_store_explicit(&slot->lastWriteMs, soundscope_ipc_now_ms(), memory_order_relaxed);
    atomic_store_explicit(&slot->writeCount, w + frames, memory_order_release);
}

uint32_t soundscope_ipc_slot_read(
    const SoundScopeChannelSlot *slot,
    uint64_t *ioReadCount,
    float *outLeft,
    float *outRight,
    uint32_t maxFrames
) {
    if (!slot || !ioReadCount || !outLeft || !outRight || maxFrames == 0) {
        return 0;
    }
    uint64_t w = atomic_load_explicit(&slot->writeCount, memory_order_acquire);
    uint64_t r = *ioReadCount;
    if (w <= r) {
        return 0;
    }
    uint64_t avail = w - r;
    if (avail > SOUNDSCOPE_RING_CAPACITY) {
        r = w - SOUNDSCOPE_RING_CAPACITY;
        avail = SOUNDSCOPE_RING_CAPACITY;
    }
    uint32_t count = (avail > maxFrames) ? maxFrames : (uint32_t)avail;
    if (avail > maxFrames) {
        r = w - maxFrames;
    }
    for (uint32_t i = 0; i < count; ++i) {
        uint32_t idx = (uint32_t)((r + i) & SOUNDSCOPE_RING_MASK);
        outLeft[i] = slot->left[idx];
        outRight[i] = slot->right[idx];
    }
    *ioReadCount = r + count;
    return count;
}
