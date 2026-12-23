#pragma once
#include <stdbool.h>
#include <stdatomic.h>

// Process-local diagnostics only. No allocation or I/O happens inside hooks.
enum WALFDiagIndex {
    WALFDiagAppPayload = 0,   // WAPBClientPayload_UserAgent_AppVersion accessors
    WALFDiagAppFunctions,     // SharedModules build version/hash/date
    WALFDiagExpiry,           // build expiry methods and dates
    WALFDiagOSPayload,        // WAPBClientPayload_UserAgent osVersion/osBuildNumber
    WALFDiagOSFunctions,      // WASystemVersion / UA / deprecation helpers
    WALFDiagOSLocal,          // sysctl, UIDevice, NSProcessInfo, SystemVersion.plist
    WALFDiagBanner,           // banner/alert filters
    WALFDiagCompanion,        // companion history-sync bootstrap / timeout logout
    WALFDiagMessageDelivery,  // outgoing message reporting token (AB property 8860)
    WALFDiagCount
};

// Values below Installed describe a failed/pending installation; values at
// or above Installed describe a successfully installed hook or rebind.
enum WALFDiagState {
    WALFDiagPending = 0,
    WALFDiagOff,
    WALFDiagNoClass,
    WALFDiagMismatch,
    WALFDiagUnavailable,
    WALFDiagInstalled,
    WALFDiagRegistered
};

static bool walfDiagEnabled;
static _Thread_local bool walfDiagWriting;
static _Atomic unsigned walfDiagState[WALFDiagCount];
static _Atomic bool walfDiagCalled[WALFDiagCount];

static inline void WALFDiagSet(unsigned index, unsigned state) {
    if (walfDiagEnabled && index < WALFDiagCount)
        atomic_store_explicit(&walfDiagState[index], state, memory_order_relaxed);
}
static inline void WALFDiagSeen(unsigned index) {
    if (walfDiagEnabled && !walfDiagWriting && index < WALFDiagCount)
        atomic_store_explicit(&walfDiagCalled[index], true, memory_order_relaxed);
}
static inline void WALFDiagSuccess(unsigned index, unsigned state) {
    if (!walfDiagEnabled || index >= WALFDiagCount) return;
    unsigned current = atomic_load_explicit(&walfDiagState[index], memory_order_relaxed);
    if (current == WALFDiagInstalled) return;
    if (state == WALFDiagInstalled || current < WALFDiagInstalled)
        atomic_store_explicit(&walfDiagState[index], state, memory_order_relaxed);
}
static inline void WALFDiagFail(unsigned index, unsigned state) {
    if (!walfDiagEnabled || index >= WALFDiagCount) return;
    if (atomic_load_explicit(&walfDiagState[index], memory_order_relaxed) < WALFDiagInstalled)
        atomic_store_explicit(&walfDiagState[index], state, memory_order_relaxed);
}
