// Test-only adapter for the Windows hev build. All packets stay in memory.
// This is linked instead of hev-wintun.o. No adapter or routes are created.
#include <windows.h>
#include <string.h>
#include "hev-wintun.h"

#define QA_API __declspec(dllexport)
#define CAPACITY 16

typedef struct {
    int size;
    unsigned char bytes[2048];
} Packet;

static SRWLOCK lock = SRWLOCK_INIT;
static HANDLE available;
static Packet input, output[CAPACITY];
static unsigned int head, tail;
static int receiving;
static int configured;

QA_API int HopperQaInject(const unsigned char* packet, int size) {
    int ok = 0;
    AcquireSRWLockExclusive(&lock);
    if (available && !input.size && size > 0 && size <= sizeof(input.bytes)) {
        memcpy(input.bytes, packet, size);
        input.size = size;
        SetEvent(available);
        ok = 1;
    }
    ReleaseSRWLockExclusive(&lock);
    return ok;
}

QA_API int HopperQaRead(unsigned char* packet, int capacity) {
    int size = 0;
    AcquireSRWLockExclusive(&lock);
    if (head != tail) {
        Packet* source = &output[head % CAPACITY];
        if (capacity >= source->size) {
            size = source->size;
            memcpy(packet, source->bytes, size);
            ++head;
        }
    }
    ReleaseSRWLockExclusive(&lock);
    return size;
}

HevWinTun* hev_wintun_open(void) {
    configured = 0;
    return &configured;
}
void hev_wintun_close(HevWinTun* self) {}
HevWinTunAdapter* hev_wintun_adapter_create(const char* name, const char* guid) {
    return strcmp(name, "Hopper") == 0 ? &configured : NULL;
}
void hev_wintun_adapter_close(HevWinTunAdapter* adapter) {}
int hev_wintun_adapter_get_index(HevWinTunAdapter* adapter) { return 42; }
int hev_wintun_adapter_set_mtu(HevWinTunAdapter* adapter, int mtu) {
    if (mtu != 1500) return -1;
    configured |= 1;
    return 0;
}
int hev_wintun_adapter_set_ipv4(HevWinTunAdapter* adapter, char addr[4], unsigned int prefix) {
    const unsigned char expected[] = {198,18,0,1};
    if (prefix != 32 || memcmp(addr, expected, 4)) return -1;
    configured |= 2;
    return 0;
}
int hev_wintun_adapter_set_ipv6(HevWinTunAdapter* adapter, char addr[16], unsigned int prefix) {
    const unsigned char expected[] = {0xfd,0x89,0x68,0x6f,0x70,0x70,0,0,0,0,0,0,0,0,0,1};
    if (prefix != 128 || memcmp(addr, expected, 16)) return -1;
    configured |= 4;
    return 0;
}

HevWinTunSession* hev_wintun_session_start(HevWinTunAdapter* adapter, unsigned int capacity) {
    if (configured != 7) return NULL;
    AcquireSRWLockExclusive(&lock);
    head = tail = 0;
    input.size = receiving = 0;
    available = CreateEventW(NULL, FALSE, FALSE, NULL);
    ReleaseSRWLockExclusive(&lock);
    return available;
}
void hev_wintun_session_stop(HevWinTunSession* session) {
    AcquireSRWLockExclusive(&lock);
    if (available) CloseHandle(available);
    available = NULL;
    ReleaseSRWLockExclusive(&lock);
}
void* hev_wintun_session_get_read_wait_event(HevWinTunSession* session) {
    return session;
}
void* hev_wintun_session_receive(HevWinTunSession* session, int* size) {
    void* packet = NULL;
    AcquireSRWLockExclusive(&lock);
    if (!receiving && input.size) {
        receiving = 1;
        *size = input.size;
        packet = input.bytes;
    }
    ReleaseSRWLockExclusive(&lock);
    return packet;
}
void hev_wintun_session_release(HevWinTunSession* session, void* packet) {
    AcquireSRWLockExclusive(&lock);
    receiving = input.size = 0;
    ReleaseSRWLockExclusive(&lock);
}
void* hev_wintun_session_allocate(HevWinTunSession* session, int size) {
    // hev has one writer. Only publish the slot once it has been filled.
    Packet* slot = NULL;
    AcquireSRWLockExclusive(&lock);
    if (tail - head < CAPACITY && size > 0 && size <= sizeof(output[0].bytes)) {
        slot = &output[tail % CAPACITY];
        slot->size = size;
    }
    ReleaseSRWLockExclusive(&lock);
    return slot ? slot->bytes : NULL;
}
void hev_wintun_session_send(HevWinTunSession* session, void* packet) {
    AcquireSRWLockExclusive(&lock);
    ++tail;
    ReleaseSRWLockExclusive(&lock);
}
unsigned int hev_wintun_get_last_error(void) { return HEV_WINTUN_EAGAIN; }
